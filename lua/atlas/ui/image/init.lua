local clipboard = require("atlas.ui.image.clipboard")
local logger = require("atlas.core.logger")
local native = require("atlas.ui.image.native")
local notify = require("atlas.core.notify")
local snacks = require("atlas.ui.image.snacks")
local spinner = require("atlas.ui.components.spinner")
local utils = require("atlas.ui.shared.utils")
local view = require("atlas.ui.popups.view")

local M = {}

local MAX_IMAGE_HEIGHT = 15
local CACHE_DIRECTORY = vim.fn.tempname()

---@class AtlasImage
---@field close fun()

---@class AtlasImageBackend
---@field available fun(): boolean
---@field supports fun(path: string): boolean
---@field show fun(buf: integer, content: string, path: string, area: { line: integer, max_height: integer }|nil): AtlasImage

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
---@param area { line: integer, max_height: integer }|nil Below this line, or the whole window when nil.
---@return AtlasImage
function M.show(buf, content, path, area)
	local current = backend()
	if not current then
		return { close = function() end }
	end
	return current.show(buf, content, path, area)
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
---@param on_done fun(content: string|nil, name: string|nil, err: string|nil)
---@return { cancel: fun() }
local function download(url, opts, on_done)
	local path = CACHE_DIRECTORY .. "/" .. vim.fn.sha256(url)
	local cached = io.open(path, "rb")
	if cached then
		local content = cached:read("*a")
		cached:close()
		local cancelled = false
		vim.schedule(function()
			if not cancelled then
				on_done(content, "image." .. (extension(content) or ""))
			end
		end)
		return {
			cancel = function()
				cancelled = true
			end,
		}
	end

	local images = require("atlas.providers")[opts.provider].capabilities.images
	return images.download(url, opts.ref, function(content, err)
		if not content then
			logger.logerror("Image download failed", { url = url, error = err })
			on_done(nil, nil, err)
			return
		end

		vim.fn.mkdir(CACHE_DIRECTORY, "p")
		local file = io.open(path, "wb")
		if file then
			file:write(content)
			file:close()
		end
		on_done(content, "image." .. (extension(content) or ""))
	end)
end

---@param url string
---@param opts { provider: AtlasProviderId, ref?: string }
function M.open(url, opts)
	if not backend() then
		notify.warn("No image support")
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

	local request = download(url, opts, function(content, name, err)
		loading:stop()
		if not content or not name then
			vim.api.nvim_win_close(win, true)
			notify.error("Unable to load the image: " .. tostring(err))
			return
		end

		if not M.supports(name) then
			vim.api.nvim_win_close(win, true)
			notify.warn("Can't show this image format")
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

---Draws the images of a Markdown buffer in virtual lines below them.
---@param buf integer
---@param win integer
---@param opts { provider: AtlasProviderId, ref?: string }
function M.attach(buf, win, opts)
	if not backend() or not require("atlas.providers")[opts.provider].capabilities.images then
		return
	end

	local areas = {}
	for index, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
		local url = line:match("!%[[^%]]*%]%(([^)%s]+)") or line:match("<img[^>]-src=[\"']([^\"']+)")
		if url then
			table.insert(areas, { url = url, line = index, max_height = MAX_IMAGE_HEIGHT })
		end
	end
	if #areas == 0 then
		return
	end

	local config = vim.api.nvim_win_get_config(win)
	local height = math.min(config.height + #areas * MAX_IMAGE_HEIGHT, vim.o.lines - 6)
	vim.api.nvim_win_set_config(win, {
		relative = config.relative,
		row = math.floor((vim.o.lines - height) / 2),
		col = config.col,
		height = height,
	})

	local requests, shown = {}, {}
	for _, area in ipairs(areas) do
		table.insert(
			requests,
			download(area.url, opts, function(content, name)
				if content and name and M.supports(name) and vim.api.nvim_buf_is_valid(buf) then
					table.insert(shown, M.show(buf, content, name, area))
				end
			end)
		)
	end

	vim.api.nvim_create_autocmd("WinClosed", {
		pattern = tostring(win),
		once = true,
		callback = function()
			for _, request in ipairs(requests) do
				request.cancel()
			end
			for _, image in ipairs(shown) do
				image.close()
			end
		end,
	})
end

---@param buf integer
---@param opts { provider: AtlasProviderId, repository?: string, pr?: PullRequestRef, issue?: IssueRef }
function M.paste(buf, opts)
	local row, col = unpack(vim.api.nvim_win_get_cursor(0))
	local match = vim.fn.matchstrpos(vim.api.nvim_get_current_line(), [[\f*\%]] .. (col + 1) .. [[c\f*]])
	local file = match[1] ~= "" and clipboard.copy_image(vim.fs.normalize(match[1])) or nil
	local path = file or clipboard.save_image()
	if not path then
		notify.warn("No image in the clipboard")
		return
	end

	local placeholder = "![Uploading " .. vim.fn.fnamemodify(path, ":t") .. "…]()"
	if file then
		vim.api.nvim_buf_set_text(buf, row - 1, match[2], row - 1, match[3], { placeholder })
	else
		vim.api.nvim_put({ placeholder }, "c", true, true)
	end

	local images = require("atlas.providers")[opts.provider].capabilities.images
	images.upload(path, opts, function(url, err)
		os.remove(path)
		if not url then
			notify.error("Unable to upload the image: " .. tostring(err))
		end
		if not vim.api.nvim_buf_is_valid(buf) then
			return
		end

		for index, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
			local start = line:find(placeholder, 1, true)
			if start then
				local text = url and "![image](" .. url .. ")" or ""
				vim.api.nvim_buf_set_text(buf, index - 1, start - 1, index - 1, start - 1 + #placeholder, { text })
				return
			end
		end
	end)
end

return M
