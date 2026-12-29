local M = {}

local config = require("atlas.config")
local keymaps = require("atlas.core.keymaps")
local notify = require("atlas.core.notify")
local providers = require("atlas.providers")
local prompt = require("atlas.ui.prompt")

local labels = { merge = "Merge", squash = "Squash" }
local namespace = vim.api.nvim_create_namespace("atlas.pulls.merge")

---@class PullsMergeState
---@field pr PullRequest
---@field callbacks { on_submit: fun(options: PullsMergeOpts, completed: fun(ok: boolean)), on_cancel: fun() }
---@field options PullsMergeOpts
---@field drafts { merge?: string, squash?: string }
---@field status "editing"|"loading"|"submitting"|"finished"
---@field buf integer
---@field footer string[]
---@field hints table<string, "method"|"delete_source_branch">
---@field submit_label string|nil
---@field submitting_label string
---@field hidden_options table<string, boolean>

---@param pr PullRequest
---@return PullsMergeOpts
local function defaults(pr)
	local pulls = config.options.pulls
	---@cast pulls AtlasPullsConfig
	local settings = vim.tbl_get(pulls, "repo_config", "settings", pr.repo_full_name) or {}
	local delete_source_branch = settings.delete_source_branch
	if delete_source_branch == nil then
		delete_source_branch = pulls.default_delete_source_branch
	end
	return {
		method = (settings.merge_method or pulls.default_merge_method) == "squash" and "squash" or "merge",
		delete_source_branch = delete_source_branch == true,
	}
end

---@param state PullsMergeState
---@return string
local function read_message(state)
	local lines = vim.tbl_filter(function(line)
		return line:sub(1, 1) ~= "#"
	end, vim.api.nvim_buf_get_lines(state.buf, 0, -1, false))
	return vim.trim(table.concat(lines, "\n"))
end

---@param state PullsMergeState
local function save_draft(state)
	vim.api.nvim_buf_call(state.buf, function()
		vim.cmd("silent write")
	end)
end

---@param state PullsMergeState
---@param message string|nil
local function render(state, message)
	if message then
		local lines = vim.split(message, "\n", { plain = true })
		vim.list_extend(lines, state.footer)
		vim.bo[state.buf].modifiable = true
		vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
		save_draft(state)
	end
	vim.bo[state.buf].modifiable = state.status == "editing"
	local values = {
		method = labels[state.options.method],
		delete_source_branch = state.options.delete_source_branch and "Yes" or "No",
	}
	if state.status == "submitting" then
		values.method = values.method .. " (" .. state.submitting_label .. ")"
	end
	vim.api.nvim_buf_clear_namespace(state.buf, namespace, 0, -1)
	for row, line in ipairs(vim.api.nvim_buf_get_lines(state.buf, 0, -1, false)) do
		local value = values[state.hints[line]]
		if value then
			vim.api.nvim_buf_set_extmark(state.buf, namespace, row - 1, 0, {
				virt_text = { { value } },
				virt_text_pos = "eol",
			})
		end
	end
end

---@param pr PullRequest
---@param commits PullsCommit[]
---@return string
local function squash_message(pr, commits)
	if #commits == 1 then
		local message = vim.trim(commits[1].message):gsub("\r\n", "\n")
		local title, body = message:match("^([^\n]*)\n*(.*)$")
		return body == "" and title or title .. "\n\n" .. body
	end

	local messages = {}
	for i = #commits, 1, -1 do
		local text = vim.trim(commits[i].message):gsub("\r\n", "\n")
		messages[#messages + 1] = "* " .. text:gsub("\n([^\n])", "\n  %1")
	end
	return #messages == 0 and pr.title or pr.title .. "\n\n" .. table.concat(messages, "\n")
end

---@param state PullsMergeState
local function load_message(state)
	local method = state.options.method
	local draft = state.drafts[method]
	if draft then
		state.status = "editing"
		render(state, draft)
		return
	end

	local core = providers.load(state.pr.provider, "pulls").capabilities.core

	local function finish(message, err)
		if not vim.api.nvim_buf_is_valid(state.buf) then
			return
		end
		state.drafts[method] = message
		state.status = "editing"
		render(state, message)
		if err then
			notify.error("Could not load commit messages: " .. err .. ". Enter a message manually.")
		end
	end

	-- GitHub and GitLab build the message on the server, the rest get it from the commits
	local fetch_commits = method == "squash" and core.fetch_commits
	if not core.fetch_merge_message and not fetch_commits then
		finish(state.pr.title)
		return
	end

	state.status = "loading"
	render(state, "Loading commit messages...")

	if core.fetch_merge_message then
		core.fetch_merge_message(state.pr, method, function(message, err)
			if not message then
				finish(state.pr.title, err)
			elseif message.body == "" then
				finish(message.title)
			else
				finish(message.title .. "\n\n" .. message.body)
			end
		end)
	elseif fetch_commits then
		fetch_commits(state.pr, { force_refresh = true }, function(commits, err)
			finish(commits and squash_message(state.pr, commits) or state.pr.title, err)
		end)
	end
end

---@param state PullsMergeState
local function close(state)
	for _, win in ipairs(vim.fn.win_findbuf(state.buf)) do
		pcall(vim.api.nvim_win_close, win, true)
	end
	if vim.api.nvim_buf_is_valid(state.buf) then
		vim.api.nvim_buf_delete(state.buf, { force = true })
	end
end

---@param state PullsMergeState
local function submit(state)
	if state.status ~= "editing" then
		return
	end
	vim.cmd("stopinsert")
	save_draft(state)
	local lines = vim.split(read_message(state), "\n", { plain = true })
	local subject = vim.trim(table.remove(lines, 1) or "")
	if subject == "" then
		notify.warn("Commit title cannot be empty")
		return
	end
	if lines[1] == "" then
		table.remove(lines, 1)
	end
	local options = {
		method = state.options.method,
		delete_source_branch = state.options.delete_source_branch,
		subject = subject,
		body = table.concat(lines, "\n"),
	}
	local target = string.format("%s #%s", state.pr.repo_full_name, state.pr.id)
	local question = ""
	if state.submit_label then
		question = string.format("%s (%s) for %s?", state.submit_label, labels[options.method], target)
	else
		question = string.format("%s %s?", labels[options.method], target)
	end
	prompt.confirm(question, function()
		if state.status ~= "editing" or not vim.api.nvim_buf_is_valid(state.buf) then
			return
		end
		state.status = "submitting"
		render(state)
		state.callbacks.on_submit(options, function(ok)
			if not vim.api.nvim_buf_is_valid(state.buf) then
				state.status = "finished"
				if not ok then
					state.callbacks.on_cancel()
				end
				return
			end
			if ok then
				state.status = "finished"
				close(state)
			else
				state.status = "editing"
				render(state)
			end
		end)
	end)
end

---@param state PullsMergeState
local function cancel(state)
	if state.status ~= "submitting" then
		close(state)
	end
end

---@param state PullsMergeState
local function change_method(state)
	if state.status ~= "editing" then
		return
	end
	state.drafts[state.options.method] = read_message(state)
	state.options.method = state.options.method == "merge" and "squash" or "merge"
	load_message(state)
end

---@param state PullsMergeState
local function toggle_delete(state)
	if state.status ~= "submitting" then
		state.options.delete_source_branch = not state.options.delete_source_branch
		render(state)
	end
end

---@param state PullsMergeState
---@return integer win
local function setup_buffer(state)
	local path = vim.fn.tempname() .. "_COMMIT_EDITMSG"
	state.buf = vim.api.nvim_create_buf(false, false)
	vim.api.nvim_buf_set_name(state.buf, path)
	vim.bo[state.buf].bufhidden = "wipe"
	vim.bo[state.buf].swapfile = false
	vim.bo[state.buf].modeline = false
	vim.bo[state.buf].filetype = "gitcommit"
	vim.cmd("botright " .. math.max(14, math.floor(vim.o.lines * 0.35)) .. "split")
	local win = vim.api.nvim_get_current_win()
	vim.api.nvim_win_set_buf(win, state.buf)
	for key, value in pairs({
		number = false,
		relativenumber = false,
		list = false,
		signcolumn = "no",
		diff = false,
		scrollbind = false,
		cursorbind = false,
		foldenable = false,
		wrap = true,
		linebreak = true,
		winbar = "",
	}) do
		vim.wo[win][key] = value
	end
	vim.api.nvim_create_autocmd("BufWipeout", {
		buffer = state.buf,
		once = true,
		callback = function()
			vim.fn.delete(path)
			if state.status ~= "finished" and state.status ~= "submitting" then
				state.status = "finished"
				state.callbacks.on_cancel()
			end
		end,
	})
	return win
end

---@param state PullsMergeState
local function setup_keymaps(state)
	local bindings = {}
	for _, binding in ipairs({
		{
			action = "pulls.merge.method",
			mode = "n",
			callback = change_method,
			label = "Method:",
			option = "method",
		},
		{
			action = "pulls.merge.delete_branch",
			mode = "n",
			callback = toggle_delete,
			label = "Delete source branch:",
			option = "delete_source_branch",
		},
		{ action = "ui.submit", mode = { "n", "i" }, callback = submit, desc = state.submit_label },
		{ action = "ui.close", mode = "n", callback = cancel },
	}) do
		local keymap = keymaps.resolve(binding.action)
		local hidden = state.hidden_options[binding.option]
		if keymap and not hidden then
			binding.keys = keymap.key
			binding.desc = binding.desc or keymap.desc
			bindings[#bindings + 1] = binding
		end
	end
	state.footer = {
		"",
		"",
		"# Edit the title above and add an optional description.",
		"#",
		string.format(
			"# %s #%s · %s → %s",
			state.pr.repo_full_name,
			state.pr.id,
			state.pr.source.branch,
			state.pr.destination.branch
		),
		"#",
	}
	state.hints = {}
	for _, binding in ipairs(bindings) do
		for _, key in ipairs(binding.keys) do
			vim.keymap.set(binding.mode, key, function()
				binding.callback(state)
			end, { buffer = state.buf, silent = true, nowait = true, desc = binding.desc })
		end
		if #binding.keys > 0 then
			local line = string.format("# %-8s %s", table.concat(binding.keys, "/"), binding.label or binding.desc)
			state.footer[#state.footer + 1] = line
			if binding.option then
				state.hints[line] = binding.option
			end
		end
	end
	vim.list_extend(state.footer, { "#", "# Lines starting with '#' will be ignored." })
	keymaps.submit_commands(state.buf, function()
		submit(state)
	end)
end

---@class PullsMergeBufferOpts
---@field submit_label string|nil
---@field submitting_label string|nil
---@field hidden_options table<string, boolean>|nil

---@param pr PullRequest
---@param callbacks { on_submit: fun(options: PullsMergeOpts, completed: fun(ok: boolean)), on_cancel: fun() }
---@param opts PullsMergeBufferOpts|nil
---@return integer buf, integer win
function M.open(pr, callbacks, opts)
	opts = opts or {}
	local state = {
		pr = pr,
		callbacks = callbacks,
		options = defaults(pr),
		drafts = {},
		status = "editing",
		submit_label = opts.submit_label,
		submitting_label = opts.submitting_label or "merging...",
		hidden_options = opts.hidden_options or {},
	}
	local win = setup_buffer(state)
	setup_keymaps(state)
	load_message(state)
	vim.api.nvim_win_set_cursor(win, { 1, 0 })
	return state.buf, win
end

return M
