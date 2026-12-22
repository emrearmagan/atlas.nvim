describe("ui.image", function()
	local original_vim, original_io, original_loaded, original_preload
	local image, snacks_image, pending, placed, cleaned, writes, buffers
	local modules = {
		"atlas.ui.image",
		"atlas.ui.image.snacks",
		"atlas.ui.image.native",
		"atlas.core.logger",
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

	before_each(function()
		original_vim, original_io = vim, io
		original_loaded, original_preload = {}, {}
		for _, name in ipairs(modules) do
			original_loaded[name], original_preload[name] = package.loaded[name], package.preload[name]
			package.loaded[name], package.preload[name] = nil, nil
		end
		package.loaded["atlas.core.logger"] = { logerror = function() end }
		pending, placed, cleaned, writes = {}, {}, {}, {}
		buffers = { [1] = {}, [2] = {} }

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

		_G.vim = setmetatable({
			api = {
				nvim_buf_is_valid = function(buf)
					return buffers[buf] ~= nil
				end,
				nvim_buf_get_lines = function(buf)
					return buffers[buf].lines or { "Binary file" }
				end,
				nvim_buf_set_text = function(buf, row, start_col, _, end_col, text)
					local line = (buffers[buf].lines or { "Binary file" })[row + 1]
					buffers[buf].lines = { line:sub(1, start_col) .. text[1] .. line:sub(end_col + 1) }
				end,
			},
			fn = {
				tempname = function()
					return "/image-test"
				end,
				sha256 = function()
					return "hash"
				end,
				fnamemodify = function(path)
					return path:match("%.([^%.]+)$")
				end,
				filereadable = function()
					return 0
				end,
				mkdir = function() end,
			},
			bo = buffers,
			ui = {},
		}, { __index = original_vim })
		-- selene: allow(global_usage)
		_G.io = setmetatable({
			open = function(path, mode)
				if path:sub(1, 12) ~= "/image-test/" then
					return original_io.open(path, mode)
				end
				return {
					write = function(_, content)
						writes[path] = content
						return true
					end,
					close = function()
						return true
					end,
				}
			end,
		}, { __index = original_io })

		image = require("atlas.ui.image")
	end)

	after_each(function()
		_G.vim = original_vim
		-- selene: allow(global_usage)
		_G.io = original_io
		for _, name in ipairs(modules) do
			package.loaded[name], package.preload[name] = original_loaded[name], original_preload[name]
		end
	end)

	it("replaces the placeholder with the exact image bytes", function()
		image.show(1, bytes, "shot.png")
		assert.are.equal(0, #placed)

		detect()
		assert.are.equal(1, #placed)
		assert.are.equal(1, placed[1].buf)
		assert.are.equal(bytes, writes[placed[1].src])
		assert.are.same({ "" }, buffers[1].lines)
	end)

	it("does not place an image closed before the terminal answered", function()
		image.show(1, bytes, "shot.png").close()
		detect()

		assert.are.equal(0, #placed)
		assert.is_nil(buffers[1].lines)
	end)

	it("keeps the placeholder when the terminal cannot show images", function()
		snacks_image.supports_terminal = function()
			return false
		end
		image.show(1, bytes, "shot.png")
		detect()

		assert.are.equal(0, #placed)
		assert.is_nil(buffers[1].lines)
	end)

	it("cleans up only images that were placed", function()
		local shown = image.show(1, bytes, "shot.png")
		detect()
		local waiting = image.show(2, bytes, "other.png")

		shown.close()
		waiting.close()
		assert.are.same({ 1 }, cleaned)
	end)
end)
