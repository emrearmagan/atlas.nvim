describe("ui.picker.backend_opts", function()
	local config = require("atlas.config")
	local picker = require("atlas.ui.picker")
	local original_options

	before_each(function()
		original_options = config.options
		config.options = { ui = {} }
	end)

	after_each(function()
		config.options = original_options
	end)

	it("deep merges a table into the backend options", function()
		config.options.ui.picker = { opts = { snacks = { layout = { preset = "ivy" } } } }

		local opts = picker.backend_opts("snacks", { title = "PRs", layout = { layout = { width = 0.8 } } }, {})

		assert.are.same({ title = "PRs", layout = { preset = "ivy", layout = { width = 0.8 } } }, opts)
	end)

	it("lets a function replace the backend options", function()
		local request = { title = "PRs" }
		config.options.ui.picker = {
			opts = {
				snacks = function(opts, req)
					return { title = opts.title .. " " .. req.title, layout = "ivy" }
				end,
			},
		}

		local opts = picker.backend_opts("snacks", { title = "Review", layout = { layout = { width = 0.8 } } }, request)

		assert.are.same({ title = "Review PRs", layout = "ivy" }, opts)
	end)

	it("only applies options for the given backend", function()
		config.options.ui.picker = { opts = { ["fzf-lua"] = { winopts = { row = 1 } } } }

		assert.are.same({ title = "PRs" }, picker.backend_opts("snacks", { title = "PRs" }, {}))
	end)
end)
