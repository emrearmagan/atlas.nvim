describe("ui.image", function()
	local image, snacks_image, pending, placed, cleaned, buffers
	local modules = {
		"atlas.ui.image",
		"atlas.ui.image.snacks",
		"atlas.ui.image.native",
		"snacks",
		"snacks.image",
	}
	local bytes = "png\0\r\n\255"

	local function detect()
		local callbacks = pending
		pending = {}
		for _, callback in ipairs(callbacks) do
			callback()
		end
	end

	---@param buf integer
	---@return string[]
	local function lines(buf)
		return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
	end

	---@param path string
	---@return string
	local function read(path)
		local file = assert(io.open(path, "rb"))
		local content = file:read("*a")
		file:close()
		return content
	end

	before_each(function()
		for _, name in ipairs(modules) do
			package.loaded[name] = nil
		end
		pending, placed, cleaned = {}, {}, {}
		buffers = {}
		for index = 1, 2 do
			buffers[index] = vim.api.nvim_create_buf(false, true)
			vim.api.nvim_buf_set_lines(buffers[index], 0, -1, false, { "Binary file" })
		end

		snacks_image = {
			supports_file = function()
				return true
			end,
			supports_terminal = function()
				return true
			end,
			terminal = {
				detect = function(callback)
					pending[#pending + 1] = callback
				end,
			},
			placement = {
				new = function(buf, src)
					placed[#placed + 1] = { buf = buf, src = src }
				end,
				clean = function(buf)
					cleaned[#cleaned + 1] = buf
				end,
			},
		}
		package.loaded.snacks = { config = { image = { enabled = true } } }
		package.loaded["snacks.image"] = snacks_image

		image = require("atlas.ui.image")
	end)

	after_each(function()
		for _, buf in ipairs(buffers) do
			vim.api.nvim_buf_delete(buf, { force = true })
		end
	end)

	it("replaces the placeholder with the exact image bytes", function()
		image.show(buffers[1], bytes, "shot.png")
		assert.are.equal(0, #placed)

		detect()
		assert.are.equal(1, #placed)
		assert.are.equal(buffers[1], placed[1].buf)
		assert.are.equal(bytes, read(placed[1].src))
		assert.are.same({ "" }, lines(buffers[1]))
	end)

	it("does not place an image closed before the terminal answered", function()
		image.show(buffers[1], bytes, "shot.png").close()
		detect()

		assert.are.equal(0, #placed)
		assert.are.same({ "Binary file" }, lines(buffers[1]))
	end)

	it("keeps the placeholder when the terminal cannot show images", function()
		snacks_image.supports_terminal = function()
			return false
		end
		image.show(buffers[1], bytes, "shot.png")
		detect()

		assert.are.equal(0, #placed)
		assert.are.same({ "Binary file" }, lines(buffers[1]))
	end)

	it("cleans up only images that were placed", function()
		local shown = image.show(buffers[1], bytes, "shot.png")
		detect()
		local waiting = image.show(buffers[2], bytes, "other.png")

		shown.close()
		waiting.close()
		assert.are.same({ buffers[1] }, cleaned)
	end)
end)
