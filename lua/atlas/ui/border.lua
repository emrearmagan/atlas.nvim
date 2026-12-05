local M = {}

local CORNERS = {
	rounded = { top_left = "╭", top_right = "╮", bottom_left = "╰", bottom_right = "╯" },
	single = { top_left = "┌", top_right = "┐", bottom_left = "└", bottom_right = "┘" },
	double = { top_left = "╔", top_right = "╗", bottom_left = "╚", bottom_right = "╝" },
	bold = { top_left = "┏", top_right = "┓", bottom_left = "┗", bottom_right = "┛" },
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

--- Corner characters for boxes drawn in buffers, falling back to "rounded".
---@return { top_left: string, top_right: string, bottom_left: string, bottom_right: string }
function M.corners()
	return CORNERS[M.get()] or CORNERS.rounded
end

return M
