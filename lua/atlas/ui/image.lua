local M = {}

local directory = vim.fn.tempname()

---@class AtlasImage
---@field close fun()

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

return M
