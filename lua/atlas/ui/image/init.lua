local logger = require("atlas.core.logger")
local native = require("atlas.ui.image.native")
local notify = require("atlas.core.notify")
local snacks = require("atlas.ui.image.snacks")
local spinner = require("atlas.ui.components.spinner")
local utils = require("atlas.ui.shared.utils")
local view = require("atlas.ui.popups.view")

local M = {}

---@class AtlasImage
---@field close fun()

---@class AtlasImageBackend
---@field available fun(): boolean
---@field supports fun(path: string): boolean
---@field show fun(buf: integer, content: string, path: string): AtlasImage

---@alias AtlasImageFormat "png"|"jpg"|"gif"|"webp"

---@return AtlasImageBackend|nil
local function backend()
	if snacks.available() then
		return snacks
	elseif native.available() then
		return native
	end
end

---@param path string
---@return boolean
function M.supports(path)
	local current = backend()
	return current ~= nil and current.supports(path)
end

---@param buf integer
---@param content string
---@param path string
---@return AtlasImage
function M.show(buf, content, path)
	local current = backend()
	if not current then
		return { close = function() end }
	end
	return current.show(buf, content, path)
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

---@param url string
---@param opts { provider: AtlasProviderId, ref?: string }
function M.open(url, opts)
	if not backend() then
		vim.ui.open(url)
		return
	end

	local buf, win = view.open({
		title = { { "Image" } },
		width = math.floor(vim.o.columns * 0.8),
		height = math.floor(vim.o.lines * 0.8),
	})

	local loading = spinner.create({
		on_tick = function(frame)
			utils.buffer.center_message(buf, win, frame .. " Loading image...")
		end,
	})
	utils.buffer.center_message(buf, win, loading:text("Loading image..."))
	loading:start()

	local request = require("atlas.providers").download_image(opts.provider, url, opts.ref, function(content, err)
		loading:stop()
		if not content then
			vim.api.nvim_win_close(win, true)
			logger.logerror("Image download failed", { url = url, error = err })
			notify.error("Unable to load the image: " .. tostring(err))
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
