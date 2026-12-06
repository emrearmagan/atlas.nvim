describe("config.setup", function()
	local config, warnings, saved_notify, saved_options

	before_each(function()
		saved_notify = package.loaded["atlas.core.notify"]
		warnings = {}
		package.loaded["atlas.core.notify"] = {
			warn = function(message)
				warnings[#warnings + 1] = message
			end,
		}
		config = require("atlas.config")
		saved_options = config.options
	end)

	after_each(function()
		package.loaded["atlas.core.notify"] = saved_notify
		config.options = saved_options
	end)

	it("warns about the removed completion keymap and drops it", function()
		config.setup({ ui = { statusline = { enable = false } }, keymaps = { editor = { complete = "<C-x><C-u>" } } })

		assert.are.same({
			"keymaps.editor.complete was removed. Trigger completion with your completion plugin or <C-x><C-o>",
		}, warnings)
		assert.is_nil(config.options.keymaps.editor.complete)
		assert.are.equal("gT", config.options.keymaps.editor.templates)
	end)

	it("does not warn without the removed keymap", function()
		config.setup({ ui = { statusline = { enable = false } } })

		assert.are.same({}, warnings)
	end)
end)
