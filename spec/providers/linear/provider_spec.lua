local config = require("atlas.config")
local providers = require("atlas.providers")

describe("Linear issues provider", function()
	local original_options, provider

	before_each(function()
		original_options = config.options
		config.options = { providers = { linear = { token = "token" } }, issues = { linear = {} } }
		provider = assert(providers.load("linear", "issues"))
	end)

	after_each(function()
		config.options = original_options
	end)

	it("defaults to the open issues assigned to the viewer", function()
		local views = provider.views()
		assert.equal(1, #views)
		assert.same({ eq = true }, views[1].filter.assignee.isMe)
		assert.equal("Linear", provider.name)
	end)

	it("builds search views from a query and a team key", function()
		local open_states = { type = { ["in"] = { "triage", "backlog", "unstarted", "started" } } }
		assert.same(
			{ name = "Search", layout = "compact", filter = { state = open_states } },
			provider.search_view({ query = "  " })
		)
		assert.same({
			name = "Search",
			layout = "compact",
			filter = { team = { key = { eq = "ROB" } }, state = open_states },
		}, provider.search_view({ repository = "ROB" }))
		assert.same(
			{ name = "Search", layout = "compact", search = "familiar" },
			provider.search_view({ query = "familiar" })
		)
		assert.same({
			name = "Search",
			layout = "compact",
			search = "familiar",
			filter = { team = { key = { eq = "ROB" } } },
		}, provider.search_view({ repository = "ROB", query = " familiar " }))
	end)
end)
