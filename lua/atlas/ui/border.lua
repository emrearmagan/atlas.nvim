local M = {}

---@class AtlasBorderChars
---@field top_left string
---@field top_right string
---@field bottom_left string
---@field bottom_right string
---@field horizontal string
---@field vertical string

---@type table<string, AtlasBorderChars>
local CHARS = {
	rounded = {
		top_left = "╭",
		top_right = "╮",
		bottom_left = "╰",
		bottom_right = "╯",
		horizontal = "─",
		vertical = "│",
	},
	single = {
		top_left = "┌",
		top_right = "┐",
		bottom_left = "└",
		bottom_right = "┘",
		horizontal = "─",
		vertical = "│",
	},
	double = {
		top_left = "╔",
		top_right = "╗",
		bottom_left = "╚",
		bottom_right = "╝",
		horizontal = "═",
		vertical = "║",
	},
	bold = {
		top_left = "┏",
		top_right = "┓",
		bottom_left = "┗",
		bottom_right = "┛",
		horizontal = "━",
		vertical = "┃",
	},
}

--- Border for floating windows: 'winborder' when set, otherwise "rounded".
---@return string|string[]
function M.get()
	local ok, winborder = pcall(function()
		return vim.o.winborder
	end)
	if not ok or not winborder or winborder == "" then
		return "rounded"
	end
	if winborder:find(",", 1, true) then
		return vim.split(winborder, ",", { plain = true })
	end
	return winborder
end

--- Characters for boxes drawn in buffers, falling back to "rounded".
---@return AtlasBorderChars
function M.chars()
	return CHARS[M.get()] or CHARS.rounded
end

return M
