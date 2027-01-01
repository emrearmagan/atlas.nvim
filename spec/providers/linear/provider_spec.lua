local config = require("atlas.config")
local providers = require("atlas.providers")

describe("Linear issues provider", function()
	it("builds search views from a query and a team key", function()
		config.options = { providers = { linear = { token = "token" } }, issues = { linear = {} } }
		local provider = assert(providers.load("linear", "issues"))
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
