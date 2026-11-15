local config = require("atlas.config")
local instances = require("atlas.providers.instances")

describe("providers.instances", function()
	local original_options

	before_each(function()
		original_options = config.options
		config.options = {
			providers = {
				gitlab = {
					base_url = "https://gitlab.com",
					token = "token",
					instances = {
						work = { base_url = "https://gitlab.example.com", token = "token" },
						client = { base_url = "https://client.example.com", token = "token" },
						---@diagnostic disable-next-line: assign-type-mismatch
						token = "token",
					},
				},
			},
		}
	end)

	after_each(function()
		instances.use("gitlab", "default")
		config.options = original_options
	end)

	it("lists the provider's own config first, then its named instances", function()
		local names = vim.tbl_map(function(instance)
			return instance.name
		end, instances.list("gitlab"))

		assert.same({ "default", "client", "work" }, names)
		assert.same({}, instances.list("github"))
	end)

	it("uses the options of the instance switched to and refuses unknown names", function()
		assert.is_true(instances.use("gitlab", "work"))
		assert.is_false(instances.use("gitlab", "missing"))
		assert.equal("https://gitlab.example.com", instances.options("gitlab").base_url)

		assert.is_true(instances.use("gitlab", "default"))
		assert.equal("https://gitlab.com", instances.options("gitlab").base_url)
	end)
end)
