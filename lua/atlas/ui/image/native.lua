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
---@return AtlasImage
function M.show(buf, content)
	local image_width, image_height = png_size(content)
	if image_height == 0 then
		return { close = function() end }
	end
	-- Cells are about twice as high as they are wide.
	local ratio = image_width / image_height * 2
	local id

	local function place()
		local win = vim.fn.win_findbuf(buf)[1]
		if not win or vim.api.nvim_win_get_tabpage(win) ~= vim.api.nvim_get_current_tabpage() then
			if id then
				vim.ui.img.del(id)
				id = nil
			end
			return
		end

		local info = vim.fn.getwininfo(win)[1]
		local border = vim.api.nvim_win_get_config(win).border or {}
		local width = info.width - info.textoff
		local height = math.floor(width / ratio)
		if height > info.height then
			height = info.height
			width = math.floor(height * ratio)
		end
		local opts = {
			row = info.winrow + info.winbar + (border[2] and border[2] ~= "" and 1 or 0),
			col = info.wincol + info.textoff + (border[8] and border[8] ~= "" and 1 or 0),
			width = math.max(width, 1),
			height = math.max(height, 1),
			zindex = 50,
		}
		vim.cmd.redraw()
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
		if id then
			vim.ui.img.del(id)
			id = nil
		end
	end
	vim.api.nvim_create_autocmd("BufWipeout", { buffer = buf, once = true, callback = close })

	utils.buffer.clear_first_line(buf)
	place()
	return { close = close }
end

return M
