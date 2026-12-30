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
---@return string
function M.format(lines, provider)
	local fence = "suggestion"
	if provider == "gitlab" then
		-- GitLab comments sit on the last line, so reach up to the first.
		fence = string.format("suggestion:-%d+0", #lines - 1)
	end
	return string.format("```%s\n%s\n```", fence, table.concat(lines, "\n"))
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

return M
