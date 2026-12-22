local utils = require("atlas.ui.shared.utils")

local M = {}

-- png_size() and the placement follow vimtex:
-- https://github.com/lervag/vimtex/blob/master/lua/vimtex/preview.lua
---@param bytes string
---@return integer, integer
local function png_size(bytes)
	if #bytes < 24 or bytes:sub(1, 8) ~= "\137PNG\r\n\26\n" then
		return 0, 0
	end

	local function u32(i)
		local a, b, c, d = bytes:byte(i, i + 3)
		return ((a * 256 + b) * 256 + c) * 256 + d
	end
	return u32(17), u32(21)
end

---@return boolean
function M.available()
	-- tmux drops the image sequences vim.ui.img sends.
	return vim.ui.img ~= nil and not vim.env.TMUX
end

---@param path string
---@return boolean
function M.supports(path)
	return vim.fn.fnamemodify(path, ":e"):lower() == "png"
end

---@param buf integer
---@param content string
---@param _ string
---@param area { line: integer, max_height: integer }|nil
---@return AtlasImage
function M.show(buf, content, _, area)
	local image_width, image_height = png_size(content)
	if image_height == 0 then
		return { close = function() end }
	end
	-- Cells are about twice as high as they are wide.
	local ratio = image_width / image_height * 2
	local id
	local namespace = vim.api.nvim_create_namespace("atlas.image")

	local popup = vim.fn.win_findbuf(buf)[1]
	local popup_info = popup and vim.fn.getwininfo(popup)[1]
	local fitted = popup_info and math.floor((popup_info.width - popup_info.textoff) / ratio) or 0
	local reserved = area and math.max(math.min(fitted, area.max_height), 1) or 0

	local filler = {}
	for index = 1, reserved do
		filler[index] = { { "" } }
	end
	local space = area and vim.api.nvim_buf_set_extmark(buf, namespace, area.line - 1, 0, { virt_lines = filler })

	local function hide()
		if id then
			vim.ui.img.del(id)
			id = nil
		end
	end

	local function place()
		local win = vim.fn.win_findbuf(buf)[1]
		if not win or vim.api.nvim_win_get_tabpage(win) ~= vim.api.nvim_get_current_tabpage() then
			hide()
			return
		end

		vim.cmd.redraw()
		local info = vim.fn.getwininfo(win)[1]
		local border = vim.api.nvim_win_get_config(win).border or {}
		local row = info.winrow + info.winbar + (border[2] and border[2] ~= "" and 1 or 0)
		local rows = info.height
		if area then
			local line = vim.api.nvim_buf_get_lines(buf, area.line - 1, area.line, false)[1] or ""
			local last = vim.fn.screenpos(win, area.line, math.max(#line, 1)).row
			if last == 0 or last + 1 + reserved > row + info.height then
				hide()
				return
			end
			row, rows = last + 1, reserved
		end

		local width = info.width - info.textoff
		local height = math.floor(width / ratio)
		if height > rows then
			height = rows
			width = math.floor(height * ratio)
		end
		local opts = {
			row = row,
			col = info.wincol + info.textoff + (border[8] and border[8] ~= "" and 1 or 0),
			width = math.max(width, 1),
			height = math.max(height, 1),
			zindex = 50,
		}
		if id then
			vim.ui.img.set(id, opts)
		else
			id = vim.ui.img.set(content, opts)
		end
	end

	local follow = vim.api.nvim_create_autocmd(
		{ "WinScrolled", "WinResized", "VimResized", "WinClosed", "TabEnter" },
		{ callback = place }
	)
	local function close()
		pcall(vim.api.nvim_del_autocmd, follow)
		hide()
		if space then
			pcall(vim.api.nvim_buf_del_extmark, buf, namespace, space)
		end
	end
	vim.api.nvim_create_autocmd("BufWipeout", { buffer = buf, once = true, callback = close })

	if not area then
		utils.buffer.clear_first_line(buf)
	end
	place()
	return { close = close }
end

return M
