local config = require("atlas.config")
local instances = require("atlas.providers.instances")
package.loaded["atlas.core.notify"] = { info = function() end }
local switch = require("atlas.commands.switch")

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

	it("switches to the instance serving a URL and keeps the active one when several serve it", function()
		config.options.providers.gitlab.instances.personal = { base_url = "https://gitlab.com", token = "token" }
		local function open(host)
			switch.target({
				provider = "gitlab",
				domain = "pulls",
				entity = "repo",
				host = host,
				url = "https://" .. host .. "/group/repo",
			})
			return instances.active("gitlab") or "default"
		end

		assert.equal("work", open("gitlab.example.com"))
		assert.equal("default", open("gitlab.com"))
		assert.equal("default", open("other.example.com"))

		instances.use("gitlab", "personal")
		assert.equal("personal", open("gitlab.com"))
	end)
end)
