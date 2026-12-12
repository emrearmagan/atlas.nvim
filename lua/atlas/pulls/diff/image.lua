local image = require("atlas.ui.image")

---@class AtlasDiffImages
---@field shown AtlasImage[] Images of the current document.
local Images = {}
Images.__index = Images

---@param path string
---@return boolean
function Images.supports_file(path)
	return image.supports(path)
end

---@param document AtlasDiffDocument|nil
---@return boolean
local function supports(document)
	if not document or not document.binary then
		return false
	end
	local file = document.file
	return (document.contents.old.binary_content ~= nil and image.supports(file.old_path or file.path))
		or (document.contents.new.binary_content ~= nil and image.supports(file.path))
end

---@param document AtlasDiffDocument|nil
---@param win integer
function Images.configure_window(document, win)
	if not supports(document) then
		return
	end
	local options = vim.wo[win][0]
	options.number = false
	options.relativenumber = false
	options.signcolumn = "no"
	options.statuscolumn = ""
end

---@return AtlasDiffImages
function Images.new()
	return setmetatable({ shown = {} }, Images)
end

function Images:clear()
	for _, shown in ipairs(self.shown) do
		shown.close()
	end
	self.shown = {}
end

---@param view AtlasDiffNativeRenderer
function Images:attach(view)
	self:clear()
	local document = view.document
	if not supports(document) then
		return
	end
	---@cast document AtlasDiffDocument

	local function show(pane, path, content)
		local buf, win = pane.buf, pane.win
		if
			content.binary_content == nil
			or not image.supports(path)
			or not win
			or not vim.api.nvim_win_is_valid(win)
			or not vim.api.nvim_buf_is_valid(buf)
			or vim.api.nvim_win_get_buf(win) ~= buf
		then
			return
		end
		table.insert(self.shown, image.show(buf, content.binary_content, path))
	end

	local file = document.file
	local old_path = file.old_path or file.path
	if file.status == "deleted" then
		show(view.right, old_path, document.contents.old)
	else
		if file.status ~= "added" then
			show(view.left, old_path, document.contents.old)
		end
		show(view.right, file.path, document.contents.new)
	end
end

return Images
