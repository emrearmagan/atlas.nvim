local git = require("atlas.core.git")
local notify = require("atlas.core.notify")
local notes = require("atlas.pulls.notes")
local note_renderer = require("atlas.pulls.notes.ui.renderer")
local requests = require("atlas.core.requests")
local review = require("atlas.pulls.actions.review")
local viewer = require("atlas.pulls.diff.viewer")
local utils = require("atlas.ui.shared.utils")

local M = {}

---@param lines string[]
---@param heading string
---@param body string
local function add_item(lines, heading, body)
	local body_lines = vim.split(vim.trim(body), "\n", { plain = true })
	lines[#lines + 1] = heading .. " - " .. body_lines[1]
	for index = 2, #body_lines do
		lines[#lines + 1] = "   " .. body_lines[index]
	end
end

---@param text string
---@param count integer
---@param noun string
local function copy(text, count, noun)
	if count == 0 then
		notify.info("No open " .. noun .. "s to export")
		return
	end
	utils.yank(text)
	notify.success(string.format("Copied %d %s", count, count == 1 and noun or noun .. "s"))
end

---@param items AtlasNote[]
local function copy_notes(items)
	local lines, count = {}, 0
	for _, note in ipairs(items) do
		if not note.resolved then
			count = count + 1
			local location = note_renderer.location(note.file_path, note)
			add_item(lines, string.format("%d. **[%s]** `%s`", count, note.type:upper(), location), note.body)
			if note.context then
				lines[#lines + 1] = "   ```" .. (vim.filetype.match({ filename = note.file_path }) or "")
				for _, line in ipairs(note.context.lines) do
					lines[#lines + 1] = "   " .. line
				end
				lines[#lines + 1] = "   ```"
			end
		end
	end
	copy(table.concat(lines, "\n"), count, "note")
end

---@param data PullsReviewData
local function copy_comments(data)
	local lines, count = {}, 0

	---@param node { comment: PullsComment, children: table[] }
	local function add_replies(node)
		for _, child in ipairs(node.children) do
			local author = child.comment.author and child.comment.author.username or "unknown"
			add_item(lines, "   - **@" .. author .. "**", child.comment.body)
			add_replies(child)
		end
	end

	for _, thread in ipairs(review.group_comments(data.comments, data.tasks)) do
		local comment = thread.comment
		if comment.state ~= "RESOLVED" and not comment.deleted then
			count = count + 1
			local position = comment.inline or comment.file
			local line = comment.inline and (comment.inline.to or comment.inline.from)
			local location = position and (line and position.path .. ":" .. line or position.path) or "pull request"
			local author = comment.author and comment.author.username or "unknown"
			add_item(lines, string.format("%d. **@%s** `%s`", count, author, location), comment.body)
			add_replies(thread)
		end
	end
	copy(table.concat(lines, "\n"), count, "comment")
end

---@param kind string|nil
function M.run(kind)
	local open = viewer.find(vim.api.nvim_get_current_tabpage())
	local session = open and open.session

	if kind == "comments" then
		if not (session and session.review) then
			notify.warn("Open a pull request review to export its comments")
			return
		end
		copy_comments(session.review)
	elseif kind == "notes" then
		if session then
			if not session.notes then
				notify.warn("Notes are unavailable")
				return
			end
			copy_notes(session.notes.items)
			return
		end

		requests.new().all({
			repository = function(done)
				return notes.repository(nil, done)
			end,
			branch = function(done)
				return git.current_branch(git.default_cwd(), done)
			end,
		}, function(values, errors)
			local data = values.repository and values.branch and notes.for_branch(values.repository, values.branch)
			if not data then
				notify.warn(errors.branch or errors.repository or "No notes for this branch")
				return
			end
			copy_notes(data.items)
		end)
	else
		notify.error("Usage: :Atlas export notes|comments", { vim_notify = true })
	end
end

return M
