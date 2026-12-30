local checkout = require("atlas.core.git.checkout")
local config = require("atlas.config")
local console = require("atlas.ui.console")
local diff_worktree = require("atlas.pulls.diff.worktree")
local git = require("atlas.core.git")
local keymaps = require("atlas.core.keymaps")
local notify = require("atlas.core.notify")

local M = {}

---@type table<string, string>
local drafts = {}

---@param action AtlasKeymapActionId
---@return string
local function key(action)
	local keymap = keymaps.resolve(action)
	return keymap and table.concat(keymap.key, "/") or ""
end

---@param root string
---@param pr PullRequest
---@param message string
---@param on_done fun(ok: boolean, sha?: string)
local function push(root, pr, message, on_done)
	local remote, remote_err = checkout.source_remote(pr)
	if remote_err then
		notify.error(remote_err)
		on_done(false)
		return
	end

	local branch = pr.source.branch
	local add = { "add", "-A", "--", "." }
	for _, entry in ipairs(config.options.pulls.worktree.link or {}) do
		add[#add + 1] = ":(exclude)" .. vim.trim(entry)
	end
	local steps = {
		add,
		{ "commit", "-m", message },
		{ "push", remote or "origin", "HEAD:refs/heads/" .. branch },
	}

	local function run(index)
		local args = steps[index]
		if not args then
			notify.info("Pushed to " .. branch)
			git.run({ "rev-parse", "HEAD" }, { cwd = root, text = true }, function(result)
				on_done(true, vim.trim(result.stdout or ""))
			end)
			return
		end
		git.run(args, { cwd = root, text = true, console = true }, function(result)
			if result.code ~= 0 then
				notify.error(string.format("git %s failed\n\n%s", args[1], vim.trim(result.stderr)))
				if args[1] == "push" then
					git.run({ "reset", "--soft", "HEAD~1" }, { cwd = root }, function()
						on_done(false)
					end)
					return
				end
				on_done(false)
				return
			end
			run(index + 1)
		end)
	end

	console.clear()
	notify.info("Pushing to " .. branch .. "...")
	run(1)
end

---@param session AtlasDiffSessionInternal
---@param pr PullRequest
---@param sha string
---@param on_done fun()
local function wait_for_head(session, pr, sha, on_done)
	local provider = session.provider
	if not provider then
		on_done()
		return
	end

	local output = console.start("Waiting for the PR to update")
	console.open(false)
	local tries = 0
	local function check()
		tries = tries + 1
		session.requests.run(function(done)
			return provider.capabilities.core.fetch_by_refs({ pr }, { force_refresh = true }, done)
		end, function(pulls)
			local head = pulls and pulls[1] and pulls[1].source.commit_hash or ""
			if head ~= "" and vim.startswith(sha, head) then
				on_done()
			elseif tries >= 10 then
				notify.warn("PR not updated yet, reload later")
				on_done()
			else
				output:write(string.format("Not updated yet (%d/10)\r\n", tries))
				vim.defer_fn(check, 1000)
			end
		end)
	end
	check()
end

---@param session AtlasDiffSessionInternal
---@param title string
---@param hint string
---@param draft string
---@param on_submit fun(message: string)
local function open_editor(session, title, hint, draft, on_submit)
	local buf = vim.api.nvim_create_buf(false, false)
	vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. "_COMMIT_EDITMSG")
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].swapfile = false
	vim.bo[buf].filetype = "gitcommit"
	vim.cmd("botright " .. math.max(12, math.floor(vim.o.lines * 0.35)) .. "split")
	local win = vim.api.nvim_get_current_win()
	vim.api.nvim_win_set_buf(win, buf)
	for name, value in pairs({
		number = false,
		relativenumber = false,
		signcolumn = "no",
		diff = false,
		scrollbind = false,
		cursorbind = false,
		foldenable = false,
		wrap = true,
	}) do
		vim.wo[win][name] = value
	end

	local function footer()
		local lines = { "# " .. title, "#", "# Changes:" }
		for _, file in ipairs(session.edits) do
			lines[#lines + 1] = string.format("#   %s: %s", file.status, file.path)
		end
		return vim.list_extend(lines, {
			"#",
			string.format("# %s %s, %s keep editing", key("ui.submit"), hint, key("ui.close")),
			"# Lines starting with '#' will be ignored.",
		})
	end
	local initial = vim.split(drafts[draft] or "", "\n", { plain = true })
	initial[#initial + 1] = ""
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.list_extend(initial, footer()))
	vim.api.nvim_win_set_cursor(win, { 1, 0 })

	vim.api.nvim_create_autocmd("BufEnter", {
		buffer = buf,
		callback = function()
			local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
			local first = #lines
			for row, line in ipairs(lines) do
				if line:sub(1, 1) == "#" then
					first = row - 1
					break
				end
			end
			vim.api.nvim_buf_set_lines(buf, first, -1, false, footer())
		end,
	})

	local function read_message()
		return vim.trim(table.concat(
			vim.tbl_filter(function(line)
				return line:sub(1, 1) ~= "#"
			end, vim.api.nvim_buf_get_lines(buf, 0, -1, false)),
			"\n"
		))
	end

	vim.api.nvim_create_autocmd("BufWipeout", {
		buffer = buf,
		callback = function()
			drafts[draft] = read_message()
		end,
	})

	local function close()
		if vim.api.nvim_win_is_valid(win) then
			vim.api.nvim_win_close(win, true)
		end
	end

	local function submit()
		local message = read_message()
		if message == "" then
			notify.warn("Message cannot be empty")
			return
		end
		vim.cmd("stopinsert")
		close()
		on_submit(message)
	end

	for action, mapping in pairs({
		["ui.submit"] = { modes = { "n", "i" }, callback = submit },
		["ui.close"] = { modes = "n", callback = close },
	}) do
		local keymap = keymaps.resolve(action)
		for _, lhs in ipairs(keymap and keymap.key or {}) do
			vim.keymap.set(mapping.modes, lhs, mapping.callback, { buffer = buf, nowait = true, silent = true })
		end
	end
	keymaps.submit_commands(buf, submit)
end

---@param session AtlasDiffSessionInternal
---@param on_done fun()
function M.commit(session, on_done)
	local root, source = session.worktree_root, session.source
	if not root or source.kind ~= "pr" then
		return
	end
	if #session.edits == 0 then
		notify.info("No edits yet")
		return
	end

	local pr = source.pr
	local draft = "commit:" .. root
	local title = string.format("Commit and push to %s (%s #%s)", pr.source.branch, pr.repo_full_name, pr.id)
	open_editor(session, title, "commit and push", draft, function(message)
		diff_worktree.save(root)
		push(root, pr, message, function(ok, sha)
			if not ok or not sha then
				return
			end
			drafts[draft] = nil
			wait_for_head(session, pr, sha, on_done)
		end)
	end)
end

return M
