local checkout = require("atlas.core.git.checkout")
local config = require("atlas.config")
local diff = require("atlas.core.git.diff")
local diff_worktree = require("atlas.pulls.diff.worktree")
local git = require("atlas.core.git")
local keymaps = require("atlas.core.keymaps")
local notify = require("atlas.core.notify")
local suggestions = require("atlas.pulls.diff.suggestions")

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
		git.run(args, { cwd = root, text = true }, function(result)
			if result.code ~= 0 then
				notify.error(string.format("git %s failed\n\n%s", args[1], vim.trim(result.stderr)))
				local undo = args[1] == "push" and "HEAD~1" or "HEAD"
				git.run({ "reset", "-q", undo }, { cwd = root }, function()
					on_done(false)
				end)
				return
			end
			run(index + 1)
		end)
	end

	notify.info("Pushing to " .. branch .. "...")
	run(1)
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
---@param on_done fun(sha: string)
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
			on_done(sha)
		end)
	end)
end

---@param session AtlasDiffSessionInternal
---@param path string
---@param line integer
---@return DiffHunk|nil
function M.edit_at(session, path, line)
	local hunks = session:head_worktree() and session.hunks and session.hunks.head[path] or {}
	for _, hunk in ipairs(hunks) do
		if hunk.new_start <= line and line < hunk.new_start + hunk.new_count then
			return hunk
		end
	end
end

---@param session AtlasDiffSessionInternal
---@param at { path: string, line: integer }
function M.discard_edit(session, at)
	local root, hunk = session:head_worktree(), M.edit_at(session, at.path, at.line)
	if not root or not hunk then
		return
	end

	session.requests.run(function(done)
		return diff.read(root, session.full_range.head_revision, at.path, done)
	end, function(content, err)
		local buf = content and diff_worktree.file_buffer(root, at.path)
		if not content or not buf then
			notify.error("Unable to discard the edit\n\n" .. tostring(err))
			return
		end
		local lines = vim.split(content, "\n", { plain = true })
		local old = vim.list_slice(lines, hunk.old_start, hunk.old_start + hunk.old_count - 1)
		vim.api.nvim_buf_set_lines(buf, hunk.new_start - 1, hunk.new_start - 1 + hunk.new_count, false, old)
		diff_worktree.save(root)
	end)
end

---@param session AtlasDiffSessionInternal
---@param at { path: string, line: integer }|nil Only the edit at this line.
---@param on_done fun(comments: { body: string, selection: AtlasDiffSelection }[], files: AtlasDiffFile[])
function M.suggestions(session, at, on_done)
	local root, pr, full = session:head_worktree(), session.source.pr, session.full_range
	if not root or not pr then
		return
	end

	session.requests.run(function(done)
		return diff.hunks(full.root, full.base_revision, full.head_revision, done)
	end, function(pr_hunks, err)
		if not pr_hunks then
			notify.error("Unable to load the pull request diff\n\n" .. tostring(err))
			return
		end

		local comments, files = {}, {}
		for _, file in ipairs(session.edits) do
			local pr_file = vim.iter(session.files):find(function(item)
				---@cast item AtlasDiffFile
				return item.path == file.path
			end)
			local hunks = session.hunks and session.hunks.head[file.path]
			if at then
				local hunk = file.path == at.path and M.edit_at(session, at.path, at.line)
				hunks = hunk and { hunk } or nil
			end
			if pr_file and hunks and file.status == "modified" then
				local lines = vim.fn.readfile(vim.fs.joinpath(root, file.path))
				-- GitLab wants the base line too when the line is unchanged in the PR.
				local function base_line(line)
					local base, hunk = diff.map_line(pr_hunks[file.path] or {}, "RIGHT", line)
					return not hunk and base or nil
				end
				for _, hunk in ipairs(hunks) do
					local suggestion = suggestions.from_edit(hunk, lines)
					local first, last = suggestion.first, suggestion.last
					local inline = {
						path = file.path,
						old_path = pr_file.old_path,
						from = base_line(last),
						to = last,
						start_from = first ~= last and base_line(first) or nil,
						start_to = first ~= last and first or nil,
						commit_hash = full.head_revision,
					}
					comments[#comments + 1] = {
						body = suggestions.format(suggestion.lines, pr.provider, last - first),
						selection = {
							file = file,
							side = "RIGHT",
							first = suggestion.new_first,
							last = suggestion.new_last,
							source_lines = lines,
							inline = inline,
						},
					}
				end
				files[#files + 1] = file
			end
		end
		on_done(comments, files)
	end)
end

-- Adds each hunk of your edits as a pending suggestion on the PR lines it replaces, then calls back with the files
-- to discard. Stops at the first error and only gives back the files that got all their suggestions in.
---@param session AtlasDiffSessionInternal
---@param on_done fun(files: AtlasDiffFile[])
function M.suggest(session, on_done)
	local pr, data, provider = session.source.pr, session.review, session.provider
	if not pr or not data or not provider then
		return
	end
	if #session.edits == 0 then
		notify.info("No edits yet")
		return
	end
	local add = assert(provider.capabilities.comments.add_comment)

	M.suggestions(session, nil, function(comments, files)
		if #files < #session.edits then
			notify.warn("Some edits couldn't be suggested")
		end
		if #comments == 0 then
			return
		end

		-- One at a time, so the first one starts the pending review and the rest join it.
		-- NOTE: Some providers can add comments in one go when creating the review, maybe add a batch capability for that ?
		local posted = {}
		local function post(index)
			local comment = comments[index]
			if not comment then
				notify.success("Pending suggestions added")
				on_done(files)
				return
			end

			session.requests.run(function(done)
				return add(
					pr,
					comment.body,
					{ inline = comment.selection.inline, pending = true, review = data.review },
					done
				)
			end, function(_, add_err)
				if add_err then
					notify.error("Unable to add suggestions\n\n" .. add_err)
					on_done(posted)
					return
				end
				data.review.pending = true
				local next_comment = comments[index + 1]
				local file = comment.selection.file
				if not next_comment or next_comment.selection.file ~= file then
					posted[#posted + 1] = file
				end
				post(index + 1)
			end)
		end
		notify.loading("Adding suggestions...")
		post(1)
	end)
end

return M
