local git = require("atlas.core.git")

---@class AtlasDiffWatcher
---@field watchers uv.uv_fs_event_t[]
local Watcher = {}
Watcher.__index = Watcher

---@param viewer AtlasDiffViewer
---@return AtlasDiffWatcher
function Watcher.new(viewer)
	local self = setmetatable({ watchers = {} }, Watcher)
	local tabpage = viewer.renderer.tabpage
	local pending = false
	local function reload()
		if pending or vim.api.nvim_get_current_tabpage() ~= tabpage then
			return
		end
		pending = true
		vim.defer_fn(function()
			pending = false
			if not viewer.session.closed then
				-- Open buffers miss edits from outside until checked, and the diff reads them.
				vim.cmd.checktime()
				viewer:reload_files()
			end
		end, 100)
	end

	vim.api.nvim_create_autocmd({ "BufWritePost", "TabEnter", "FocusGained", "FileChangedShellPost" }, {
		group = viewer.group,
		callback = reload,
	})

	local function watch(path, flags, on_change)
		local watcher = vim.uv.new_fs_event()
		if not watcher then
			return
		end
		watcher:start(
			path,
			flags,
			vim.schedule_wrap(function(err, filename)
				if not err and filename then
					on_change(filename)
				end
			end)
		)
		table.insert(self.watchers, watcher)
	end

	-- node_modules and build output change all the time, so only reload when a path git cares about changed.
	local root = viewer.session.worktree_root or viewer.session.range.root
	local paths = {}
	local function check_paths()
		local batch = vim.tbl_keys(paths)
		paths = {}
		git.run({ "check-ignore", "-z", "--stdin" }, { cwd = root, stdin = table.concat(batch, "\0") }, function(result)
			-- Exit 1 means nothing was ignored, anything above is an error.
			local ignored = vim.split(result.stdout, "\0", { plain = true, trimempty = true })
			if result.code > 1 or #ignored < #batch then
				reload()
			end
		end)
	end

	-- Live updates while other tools edit your files.
	-- libuv only watches subfolders on macOS and Windows, elsewhere saving and focus still catch up.
	watch(root, { recursive = true }, function(filename)
		if vim.api.nvim_get_current_tabpage() ~= tabpage or filename:match("^%.git[/\\]") then
			return
		end
		if next(paths) == nil then
			vim.defer_fn(check_paths, 100)
		end
		paths[filename] = true
	end)

	-- Staging only touches the index in the git dir, which linked worktrees keep outside the work tree.
	git.run({ "rev-parse", "--absolute-git-dir" }, { cwd = root }, function(result)
		if result.code == 0 and not viewer.session.closed then
			watch(vim.trim(result.stdout), {}, function(filename)
				if filename == "index" then
					reload()
				end
			end)
		end
	end)

	return self
end

function Watcher:dispose()
	for _, watcher in ipairs(self.watchers) do
		watcher:close()
	end
end

return Watcher
