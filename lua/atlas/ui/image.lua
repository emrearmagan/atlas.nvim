local logger = require("atlas.core.logger")
local notify = require("atlas.core.notify")
local spinner = require("atlas.ui.components.spinner")
local utils = require("atlas.ui.shared.utils")
local view = require("atlas.ui.popups.view")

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

---@param buf integer
---@param content string
---@param path string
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

---@param url string
---@param opts { provider: AtlasProviderId, repo?: string }
function M.open(url, opts)
	if not image_module() then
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

	local request = require("atlas.providers").download_image(opts.provider, url, opts.repo, function(content, err)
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
