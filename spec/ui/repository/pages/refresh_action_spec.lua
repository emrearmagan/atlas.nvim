describe("ui.repository.pages refresh action", function()
	local keymaps = require("atlas.core.keymaps")
	local config = require("atlas.config")

	local pages = { "builds", "branches", "tags" }

	local function refresh_entry(state)
		for _, item in ipairs(state.keymaps.General or {}) do
			if item.index == 80 then
				return item
			end
		end
		return nil
	end

	it("resolves ui.refresh and ui.refresh_view as one configurable binding", function()
		local resolved = assert(keymaps.resolve({ "ui.refresh", "ui.refresh_view" }))
		assert.is_truthy(resolved.key and #resolved.key >= 1)

		local original = vim.deepcopy(config.options.keymaps)
		config.options.keymaps.ui.refresh = false
		assert.is_truthy(keymaps.resolve({ "ui.refresh", "ui.refresh_view" }))
		config.options.keymaps.ui.refresh_view = false
		assert.is_nil(keymaps.resolve({ "ui.refresh", "ui.refresh_view" }))
		config.options.keymaps = original
	end)

	for _, page in ipairs(pages) do
		it(("the %s page wires a refresh action that reloads"):format(page), function()
			local page_keymaps = require(("atlas.ui.repository.pages.%s.keymaps"):format(page))
			local state = { sidebar_buf = 1, buf = 2, keymaps = {}, repository = {} }
			local loads = 0
			page_keymaps.setup(state, {
				load = function()
					loads = loads + 1
				end,
			})

			local entry = refresh_entry(state)
			assert.is_truthy(entry, "no refresh action registered")
			entry.callback()

			assert.equal(1, loads)
		end)
	end
end)
