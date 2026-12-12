local M = {}

local action_runner = require("atlas.core.actions")
local notify = require("atlas.core.notify")
local detail = require("atlas.pulls.ui.detail.state")
local renderer = require("atlas.pulls.ui.detail.tabs.review.renderer")
local state = require("atlas.pulls.ui.detail.tabs.review.state")
local keymaps = require("atlas.pulls.ui.detail.tabs.review.keymaps")
local review = require("atlas.pulls.actions.review")
local reactions = require("atlas.ui.shared.reactions")
local utils = require("atlas.ui.shared.utils")
local threads = require("atlas.ui.components.threads")
local view = require("atlas.ui.popups.view")

---@param pr PullRequest
---@return boolean
local function is_current(pr)
	local current = detail.current_pr
	return current ~= nil
		and tostring(current.id or "") == tostring(pr.id or "")
		and tostring(current.repo_full_name or "") == tostring(pr.repo_full_name or "")
end

M.reset = state.reset

-- Lifecycle

---@param pr PullRequest
---@param refresh fun()
---@param opts { force_refresh: boolean|nil }|nil
function M.on_select(pr, refresh, opts)
	if (state.data ~= nil or state.status == "loading") and not (opts and opts.force_refresh) then
		return
	end

	local provider = detail.provider
	local reviews = provider and provider.capabilities.reviews
	if reviews == nil then
		state.status = "Pull request provider is not available"
		refresh()
		return
	end

	local pr_id = tostring(pr.id or "")
	state.status = "loading"

	state.requests.run(function(done)
		return reviews.fetch_threads(pr, opts, done)
	end, function(data, err)
		if err or not data then
			local message = tostring(err or "Provider returned no review data")
			state.status = message
			notify.error(string.format("Failed to load review for #%s: %s", pr_id, message))
			refresh()
			return
		end

		state.data = data
		state.status = nil
		refresh()
	end)
end

---@param _pr PullRequest
---@param _details PullRequestDetails|nil
---@param width integer
---@return string[], table[], table<integer, table>|nil
function M.render(_pr, _details, width)
	if state.status then
		return renderer.render(width, state.status, nil)
	end
	local data = state.data
	return renderer.render(width, data and data.comments or nil, data and data.tasks or nil)
end

---@param _lnum integer
---@param entry table
---@return boolean
function M.is_selectable_line(_lnum, entry)
	local k = entry.kind
	return k == "header"
		or k == "content"
		or k == "thread_header"
		or k == "thread_content"
		or k == "hunk_line"
		or k == "file_header"
end

---@param _pr PullRequest
---@param entry table
function M.open_in_browser(_pr, entry)
	local comment = entry.comment
	if comment ~= nil and (entry.entity_kind == "comment" or entry.entity_kind == "task") then
		local url = tostring(comment.url or "")
		if url ~= "" then
			vim.ui.open(url)
			return true
		end
	end
end

---@param _pr PullRequest
---@param entry table|nil
function M.show_details(_pr, entry)
	local comment = entry and entry.entity_kind == "comment" and entry.comment or nil
	if entry and entry.item and comment and comment.body ~= "" then
		view.open({ title = threads.header_chunks(entry.item), text = comment.body, filetype = "markdown" })
		return
	end

	local task = entry and entry.entity_kind == "task" and entry.comment or nil
	if not task then
		return
	end

	local content = utils.task_text(task.body_display or task.body or "")
	local empty = "(empty task)"
	local lines = vim.split(content ~= "" and content or empty, "\n", { plain = true })
	lines[1] = (task.state == "RESOLVED" and "[x] " or "[ ] ") .. lines[1]

	local author = task.author
	local author_name = "Unknown"
	if author then
		if author.username and author.username ~= "" then
			author_name = author.username
		elseif author.name and author.name ~= "" then
			author_name = author.name
		end
	end
	table.insert(lines, "")
	table.insert(lines, string.format("by @%s  %s", author_name, utils.relative_time(task.created_at)))
	require("atlas.ui.popups.info").show({ lines = lines })
end

---@return boolean
function M.is_loading()
	return state.status == "loading"
end

function M.activate(buf, refresh)
	keymaps.setup(buf, refresh)
end

function M.deactivate(buf)
	keymaps.teardown(buf)
end

---@param pr PullRequest
---@return AtlasReviewActionContext|nil
local function action_context(pr)
	local provider = detail.provider
	local data = state.data
	if not provider or not data then
		return nil
	end
	return {
		provider = provider,
		pr = pr,
		data = data,
	}
end

-- Actions

---@param action "add_comment"|"edit_comment"|"delete_comment"|"toggle_resolved"
---@param pr PullRequest
---@param comment PullsComment|nil
---@param refresh fun()
local function run_comment_action(action, pr, comment, refresh)
	if not comment then
		return
	end
	local context = action_context(pr)
	if not context then
		return
	end
	context.comment = comment
	local on_update = detail.on_update
	action_runner.run(review[action], context, function(result, err)
		if not result or err then
			return
		end
		---@cast result PullsActionResult
		if result.changed_pr then
			require("atlas.pulls.ui.detail").apply_action_result(pr, on_update, result)
		elseif is_current(pr) then
			refresh()
		end
	end)
end

---@param pr PullRequest
---@param entry table
---@param refresh fun()
function M.reply_comment(pr, entry, refresh)
	run_comment_action("add_comment", pr, entry and entry.comment, refresh)
end

---@param pr PullRequest
---@param entry table
---@param refresh fun()
function M.edit_comment(pr, entry, refresh)
	run_comment_action("edit_comment", pr, entry and entry.comment, refresh)
end

---@param pr PullRequest
---@param entry table
---@param refresh fun()
function M.delete_comment(pr, entry, refresh)
	run_comment_action("delete_comment", pr, entry and entry.comment, refresh)
end

---@param pr PullRequest
---@param entry table
---@param refresh fun()
function M.react(pr, entry, refresh)
	local comment = entry and entry.comment
	local capability = detail.provider
		and detail.provider.capabilities.comments
		and detail.provider.capabilities.comments.reactions
	if not comment or comment.deleted or not capability then
		return
	end

	reactions.pick(capability, pr, comment, function()
		return is_current(pr)
	end, refresh)
end

---@param pr PullRequest
---@param entry table
---@param refresh fun()
function M.toggle_resolved(pr, entry, refresh)
	run_comment_action("toggle_resolved", pr, entry and entry.comment, refresh)
end

---@param pr PullRequest
---@param refresh fun()
function M.add_task(pr, refresh)
	local context = action_context(pr)
	if not context then
		return
	end

	local win = detail.win
	local parent = nil
	if win and vim.api.nvim_win_is_valid(win) then
		local lnum = vim.api.nvim_win_get_cursor(win)[1]
		local ent = detail.line_map[lnum]
		if ent and ent.comment and not ent.comment.is_task then
			parent = ent.comment
		end
	end
	context.comment = parent
	action_runner.run(review.add_task, context, function(result, err)
		if result and not err and is_current(pr) then
			refresh()
		end
	end)
end

return M
