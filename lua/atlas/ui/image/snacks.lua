local utils = require("atlas.ui.shared.utils")

local M = {}

local directory = vim.fn.tempname()

local function image_module()
	local ok, snacks = pcall(require, "snacks")
	if not ok or not snacks.config or not snacks.config.image or snacks.config.image.enabled ~= true then
		return nil
	end
	local loaded, image = pcall(require, "snacks.image")
	return loaded and image or nil
end

---@param path string
---@param content string
---@return string|nil
local function image_file(path, content)
	local key = vim.fn.sha256(vim.base64.encode(content))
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

---@return boolean
function M.available()
	return image_module() ~= nil
end

---@param path string
---@return boolean
function M.supports(path)
	local image = image_module()
	return image ~= nil and image.supports_file(path)
end

---@param buf integer
---@param content string
---@param path string
---@param area { line: integer, max_height: integer }|nil
---@return AtlasImage
function M.show(buf, content, path, area)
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

			if not area then
				utils.buffer.clear_first_line(buf)
			end
			-- Keep the caller's buffer and window options.
			image.placement.new(buf, file, {
				inline = true,
				conceal = true,
				auto_resize = true,
				pos = area and { area.line, 0 },
				range = area and { area.line, 0, area.line, 0 },
				max_height = area and area.max_height,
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

return M
