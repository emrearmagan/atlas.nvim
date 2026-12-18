local config = require("atlas.config")
local profiles = require("atlas.providers.profiles")
package.loaded["atlas.core.notify"] = { info = function() end }
local switch = require("atlas.commands.switch")

describe("providers.profiles", function()
	local original_options

	before_each(function()
		original_options = config.options
		config.options = {
			providers = {
				gitlab = {
					base_url = "https://gitlab.com",
					token = "token",
					profiles = {
						work = { base_url = "https://gitlab.example.com", token = "token" },
						client = { base_url = "https://client.example.com", token = "token" },
						---@diagnostic disable-next-line: assign-type-mismatch
						token = "token",
					},
				},
				jira = {
					base_url = "https://example.atlassian.net",
					token = "token",
					profiles = { personal = { base_url = "https://personal.atlassian.net", token = "token" } },
				},
			},
		}
	end)

	after_each(function()
		profiles.use("default")
		config.options = original_options
	end)

	it("lists the provider's own config first, then its profiles", function()
		local names = vim.tbl_map(function(profile)
			return profile.name
		end, profiles.list("gitlab"))

		assert.same({ "default", "client", "work" }, names)
		assert.same({}, profiles.list("github"))
		assert.same({ "default", "client", "personal", "work" }, profiles.names())
	end)

	it("switches every provider that has the profile and keeps the others on their own config", function()
		assert.is_true(profiles.use("work"))
		assert.is_false(profiles.use("missing"))
		assert.equal("https://gitlab.example.com", profiles.options("gitlab").base_url)
		assert.equal("https://example.atlassian.net", profiles.options("jira").base_url)
		assert.same({ "work", "default" }, { profiles.used("gitlab"), profiles.used("jira") })

		assert.is_true(profiles.use("default"))
		assert.equal("https://gitlab.com", profiles.options("gitlab").base_url)
	end)

	it("switches to the profile serving a URL and keeps the active one when several serve it", function()
		config.options.providers.gitlab.profiles.personal = { base_url = "https://gitlab.com", token = "token" }
		local function open(host)
			switch.target({
				provider = "gitlab",
				domain = "pulls",
				entity = "repo",
				host = host,
				url = "https://" .. host .. "/group/repo",
			})
			return profiles.active() or "default"
		end

		assert.equal("work", open("gitlab.example.com"))
		assert.equal("default", open("gitlab.com"))
		assert.equal("default", open("other.example.com"))

		profiles.use("personal")
		assert.equal("personal", open("gitlab.com"))
	end)
end)
