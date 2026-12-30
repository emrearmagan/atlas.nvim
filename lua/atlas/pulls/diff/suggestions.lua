local diff_hunks = require("atlas.ui.components.diff_hunks")
local git_diff = require("atlas.core.git.diff")
local notify = require("atlas.core.notify")
local utils = require("atlas.core.utils")

local M = {}

---@class AtlasDiffSuggestion
---@field comment PullsComment
---@field path string
---@field first integer
---@field last integer
---@field lines string[]

-- Returns the lines fenced as a suggestion for a review comment.
---@param lines string[]
---@param provider string
---@param above integer How many lines above the commented one it replaces.
---@return string
function M.format(lines, provider, above)
	local fence = "suggestion"
	if provider == "gitlab" then
		-- GitLab comments sit on the last line, so reach up to the first.
		fence = string.format("suggestion:-%d+0", above)
	end
	local code = #lines > 0 and table.concat(lines, "\n") .. "\n" or ""
	return string.format("```%s\n%s```", fence, code)
end

---@param comment PullsComment
---@return AtlasDiffSuggestion|nil
function M.parse(comment)
	local inline = comment.inline
	local open = not comment.deleted and not comment.outdated and comment.state == nil
	local range, code = comment.body:gsub("\r\n", "\n"):match("```suggestion(%S*)[ \t]*\n(.-)```")
	if not open or not inline or not inline.to or not range then
		return nil
	end

	-- The newline before the closing fence leaves an empty last line.
	local lines = vim.split(code, "\n", { plain = true })
	table.remove(lines)

	-- GitLab puts the range in the fence: suggestion:-2+0 is 2 lines above, 0 below.
	local above, below = range:match("^:%-(%d+)%+(%d+)$")
	return {
		comment = comment,
		path = inline.path,
		first = above and inline.to - tonumber(above) or inline.start_to or inline.to,
		last = below and inline.to + tonumber(below) or inline.to,
		lines = lines,
	}
end

---@param session AtlasDiffSessionInternal
---@return AtlasDiffSuggestion[]
function M.list(session)
	local suggestions = {}
	for _, comment in ipairs(session.review and session.review.comments or {}) do
		local suggestion = M.parse(comment)
		if suggestion then
			suggestions[#suggestions + 1] = suggestion
		end
	end
	return suggestions
end

-- Turns one hunk of your edits into a suggestion on the PR head lines it replaces. A suggestion needs at least one
-- line, so added lines also take the line above, or the one below at the top of the file.
---@param hunk DiffHunk From the PR head to the worktree.
---@param lines string[] The file in the worktree.
---@return { first: integer, last: integer, new_first: integer, new_last: integer, lines: string[] }
function M.from_edit(hunk, lines)
	local first, last = hunk.old_start, hunk.old_start + hunk.old_count - 1
	local new_first, new_last = hunk.new_start, hunk.new_start + hunk.new_count - 1
	if hunk.old_count == 0 and first > 0 then
		last, new_first = first, new_first - 1
	elseif hunk.old_count == 0 then
		first, last, new_last = 1, 1, new_last + 1
	end
	return {
		first = first,
		last = last,
		new_first = new_first,
		new_last = new_last,
		lines = vim.list_slice(lines, new_first, new_last),
	}
end

---@param lines string[]
---@param suggestion AtlasDiffSuggestion
---@return string[]
local function replace(lines, suggestion)
	return vim.list_extend(
		vim.list_extend(vim.list_slice(lines, 1, suggestion.first - 1), suggestion.lines),
		vim.list_slice(lines, suggestion.last + 1)
	)
end

-- Suggestions move with the lines added or removed above them and are skipped when their own lines changed.
-- Applied bottom up, so the line numbers of the ones above stay valid.
---@param lines string[] The file in the worktree.
---@param hunks DiffHunk[] From the PR head to lines.
---@param suggestions AtlasDiffSuggestion[] All for this file.
---@return string[] lines, integer applied
function M.apply_lines(lines, hunks, suggestions)
	local moved = {}
	for _, suggestion in ipairs(suggestions) do
		local first, last = git_diff.map_range(hunks, "LEFT", suggestion.first, suggestion.last)
		if first then
			moved[#moved + 1] = vim.tbl_extend("force", suggestion, { first = first, last = last })
		end
	end
	table.sort(moved, function(a, b)
		return a.first > b.first
	end)

	local applied, applied_from = 0, math.huge
	for _, suggestion in ipairs(moved) do
		if suggestion.last < applied_from then
			lines = replace(lines, suggestion)
			applied, applied_from = applied + 1, suggestion.first
		end
	end
	return lines, applied
end

---@param root string
---@param hunks table<string, DiffHunk[]> Your edits per file, from the PR head to the worktree.
---@param suggestions AtlasDiffSuggestion[]
function M.apply(root, hunks, suggestions)
	local by_path = {}
	for _, suggestion in ipairs(suggestions) do
		local path = suggestion.path
		if utils.relative_path(root, vim.fs.joinpath(root, path)) then
			by_path[path] = by_path[path] or {}
			table.insert(by_path[path], suggestion)
		else
			notify.warn("Skipped a suggestion for a file outside the repository: " .. path)
		end
	end

	local applied, skipped = 0, 0
	for path, list in pairs(by_path) do
		local file = vim.fs.joinpath(root, path)
		local lines, count = M.apply_lines(vim.fn.readfile(file, "b"), hunks[path] or {}, list)
		if count > 0 then
			vim.fn.writefile(lines, file, "b")
		end
		applied = applied + count
		skipped = skipped + #list - count
	end

	if applied > 0 then
		vim.cmd.checktime()
	end
	if skipped > 0 then
		notify.warn(string.format("Applied %d, skipped %d whose lines changed", applied, skipped))
	elseif applied > 0 then
		notify.info("Suggestions applied")
	end
end

---@param suggestion AtlasDiffSuggestion
---@param content string The commented file.
---@param width integer
---@return AtlasPickerPreview
function M.preview(suggestion, content, width)
	local new = replace(vim.split(content, "\n", { plain = true }), suggestion)
	local hunks = git_diff.hunk_lines(content, table.concat(new, "\n"))
	local file = { path = suggestion.path, status = "modified", hunks = hunks }
	local lines, highlights = diff_hunks.hunks({ file }, { max_width = width, show_file_header = false })
	return { title = suggestion.path, lines = lines, highlights = highlights }
end

return M
