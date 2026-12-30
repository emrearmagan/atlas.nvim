-- Marks lines in the sign column.
local config = require("atlas.config")

local M = {}

---@param ns integer
---@param buf integer
---@param side "LEFT"|"RIGHT"
---@param hunks DiffHunk[]
---@param status? AtlasDiffFileStatus Added and deleted files mark every line.
function M.hunks(ns, buf, side, hunks, status)
	local texts = config.options.pulls.diff.signs.hunks
	---@cast texts AtlasPullsDiffHunkSignsConfig
	local count = vim.api.nvim_buf_line_count(buf)
	if status == "added" then
		side, hunks = "RIGHT", { { old_start = 0, old_count = 0, new_start = 1, new_count = count } }
	elseif status == "deleted" then
		side, hunks = "LEFT", { { old_start = 1, old_count = count, new_start = 0, new_count = 0 } }
	end

	local function sign(line, text, group)
		vim.api.nvim_buf_set_extmark(buf, ns, math.max(1, math.min(line, count)) - 1, 0, {
			sign_text = text,
			sign_hl_group = group,
			priority = 100,
		})
	end

	for _, hunk in ipairs(hunks) do
		local start, lines, other = hunk.new_start, hunk.new_count, hunk.old_count
		local group = other == 0 and "AtlasGitSignAdd" or "AtlasGitSignChange"
		if side == "LEFT" then
			start, lines, other = hunk.old_start, hunk.old_count, hunk.new_count
			group = other == 0 and "AtlasGitSignDelete" or "AtlasGitSignChange"
		end

		if lines > 0 then
			for line = start, start + lines - 1 do
				sign(line, texts.line, group)
			end
		elseif side == "RIGHT" then
			-- Removed lines have no row here, so mark the line above them, or the first line.
			sign(start, start == 0 and texts.removed_top or texts.removed, "AtlasGitSignDelete")
		end
	end
end

---@param ns integer
---@param buf integer
---@param lookup table<integer, AtlasDiffAnnotation[]>
function M.annotations(ns, buf, lookup)
	local lines = {}
	for line, items in pairs(lookup) do
		lines[line] = true
		for _, item in ipairs(items) do
			if item.start_line and item.end_line == line then
				for range_line = item.start_line, line - 1 do
					lines[range_line] = true
				end
			end
		end
	end

	for line in pairs(lines) do
		vim.api.nvim_buf_set_extmark(buf, ns, line - 1, 0, {
			sign_text = config.options.pulls.diff.signs.comment,
			sign_hl_group = "AtlasLogInfo",
			number_hl_group = "CursorLineNr",
			priority = 1100,
		})
	end
end

-- Dim sign on lines that other commits or your edits change. Comments and notes on lines other commits change are
-- hidden here.
---@param ns integer
---@param buf integer
---@param session AtlasDiffSessionInternal
---@param file AtlasDiffFile
---@param side "LEFT"|"RIGHT"
function M.changed(ns, buf, session, file, side)
	if file.edited then
		return
	end
	local path = side == "LEFT" and file.old_path or file.path
	local count = vim.api.nvim_buf_line_count(buf)
	for _, line in ipairs(session:changed_lines(path, side)) do
		if line <= count then
			vim.api.nvim_buf_set_extmark(buf, ns, line - 1, 0, {
				sign_text = config.options.pulls.diff.signs.changed,
				sign_hl_group = "AtlasTextMuted",
				priority = 1000,
			})
		end
	end
end

---@param ns integer
---@param buf integer
---@param session AtlasDiffSessionInternal
---@param file AtlasDiffFile
function M.outdated(ns, buf, session, file)
	if file.edited then
		return
	end
	local count = vim.api.nvim_buf_line_count(buf)
	for _, line in ipairs(session:outdated_lines(file.path)) do
		if line <= count then
			vim.api.nvim_buf_set_extmark(buf, ns, line - 1, 0, {
				sign_text = config.options.pulls.diff.signs.outdated,
				sign_hl_group = "AtlasLogWarn",
				priority = 1000,
			})
		end
	end
end

return M
