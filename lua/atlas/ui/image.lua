local border = require("atlas.ui.border")
local http = require("atlas.core.http")
local keymaps = require("atlas.core.keymaps")
local spinner = require("atlas.ui.components.spinner")
local utils = require("atlas.ui.shared.utils")

local M = {}

local directory = vim.fn.tempname()

---@class AtlasImage
---@field close fun()

---@alias AtlasImageFormat "png"|"jpg"|"gif"|"webp"

local function image_module()
	local ok, snacks = pcall(require, "snacks")
	if not ok or not snacks.config or not snacks.config.image or snacks.config.image.enabled ~= true then
		return nil
	end
	local loaded, image = pcall(require, "snacks.image")
	return loaded and image or nil
end

---@param path string
---@return boolean
function M.supports(path)
	local image = image_module()
	return image ~= nil and image.supports_file(path)
end

---@param path string
---@param content string
---@return string|nil
local function image_file(path, content)
	local key = vim.fn.sha256(content)
	local file = directory .. "/" .. key .. "." .. vim.fn.fnamemodify(path, ":e")
	if vim.fn.filereadable(file) == 0 then
		vim.fn.mkdir(directory, "p")
		local output = io.open(file, "wb")
		if not output then
			return nil
		end
		local written = output:write(content)
		local closed = output:close()
		if not written or not closed then
			os.remove(file)
			return nil
		end
	end
	return file
end

---Replaces the first line of `buf` with the image once the terminal can show it.
---@param buf integer
---@param content string Image bytes.
---@param path string Name of the image, for its format.
---@return AtlasImage
function M.show(buf, content, path)
	local image = image_module()
	local closed = false
	local placed = false

	if image then
		image.terminal.detect(function()
			if closed or not image_module() or not image.supports_terminal() or not vim.api.nvim_buf_is_valid(buf) then
				return
			end
			local file = image_file(path, content)
			if not file then
				return
			end

			vim.bo[buf].readonly = false
			vim.bo[buf].modifiable = true
			-- Clear only the text, so marks on the first row stay.
			local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ""
			vim.api.nvim_buf_set_text(buf, 0, 0, 0, #line, { "" })
			vim.bo[buf].modifiable = false
			vim.bo[buf].modified = false
			vim.bo[buf].readonly = true

			-- Keep the caller's buffer and window options.
			image.placement.new(buf, file, {
				inline = true,
				conceal = true,
				auto_resize = true,
				on_update_pre = function(placement)
					-- Snacks hides extmarks itself; terminals without placeholders also need deletion.
					if #placement:state().wins == 0 then
						placement:del()
					else
						placement:show()
					end
				end,
			})
			placed = true
		end)
	end

	return {
		close = function()
			closed = true
			if placed then
				---@cast image -nil
				image.placement.clean(buf)
			end
		end,
	}
end

-- See: https://en.wikipedia.org/wiki/List_of_file_signatures
---@param content string
---@return AtlasImageFormat|nil
local function extension(content)
	if content:sub(1, 8) == "\137PNG\r\n\26\n" then
		return "png"
	elseif content:sub(1, 3) == "\255\216\255" then
		return "jpg"
	elseif content:sub(1, 4) == "GIF8" then
		return "gif"
	elseif content:sub(1, 4) == "RIFF" and content:sub(9, 12) == "WEBP" then
		return "webp"
	end
end

---Downloads the image and shows it in a float, or opens it in the browser when it can't be shown.
---@param url string
function M.open(url)
	if not image_module() then
		vim.ui.open(url)
		return
	end

	local buf = vim.api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].modifiable = false

	local width = math.floor(vim.o.columns * 0.8)
	local height = math.floor(vim.o.lines * 0.8)
	local win = vim.api.nvim_open_win(buf, true, {
		relative = "editor",
		row = math.floor((vim.o.lines - height) / 2),
		col = math.floor((vim.o.columns - width) / 2),
		width = width,
		height = height,
		style = "minimal",
		border = border.get(),
		title = " Image ",
	})

	local close = keymaps.resolve("ui.close")
	for _, key in ipairs(close and close.key or {}) do
		vim.keymap.set("n", key, function()
			vim.api.nvim_win_close(win, true)
		end, { buffer = buf, nowait = true })
	end
	vim.api.nvim_create_autocmd("WinLeave", {
		buffer = buf,
		once = true,
		callback = function()
			pcall(vim.api.nvim_win_close, win, true)
		end,
	})

	local loading = spinner.create({
		on_tick = function(frame)
			utils.buffer.center_message(buf, win, frame .. " Loading image...")
		end,
	})
	utils.buffer.center_message(buf, win, loading:text("Loading image..."))
	loading:start()

	local request = http.download(url, {}, function(content, err)
		loading:stop()
		if not content then
			utils.buffer.center_message(buf, win, "Unable to load the image: " .. tostring(err))
			return
		end

		local name = "image." .. (extension(content) or "")
		if not M.supports(name) then
			vim.api.nvim_win_close(win, true)
			vim.ui.open(url)
			return
		end

		vim.bo[buf].modifiable = true
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, { url })
		vim.bo[buf].modifiable = false
		M.show(buf, content, name)
	end)

	vim.api.nvim_create_autocmd("WinClosed", {
		pattern = tostring(win),
		once = true,
		callback = function()
			loading:stop()
			request.cancel()
		end,
	})
end

return M
