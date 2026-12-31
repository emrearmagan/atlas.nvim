local autocomplete = require("atlas.issues.providers.jira.api.autocomplete")
local prompt = require("atlas.ui.prompt")
local search = require("atlas.issues.providers.jira.completion.search")

describe("Jira JQL completion", function()
	local cached

	---@return fun(query: string): string[]
	local function open()
		local complete
		stub(prompt, "open", function(opts)
			complete = opts.complete
		end)
		stub(autocomplete, "get_data")
		stub(autocomplete, "get_cached_data", function()
			return cached
		end)
		search.edit(nil, function() end)
		return function(query)
			local cmdline = "AtlasJqlSearch " .. query
			return complete("", cmdline, #cmdline)
		end
	end

	before_each(function()
		cached = nil
	end)

	it("completes a field, its operators, a matching function and the next clause", function()
		local complete = open()
		for _, case in ipairs({
			{ "st", { "status" } },
			{ "summary ", { "!~ ", "is ", "is not ", "~ " } },
			{ "status is n", { "is not " } },
			{ "assignee = ", { "currentUser()" } },
			{ "assignee = currentUser() a", { "assignee", "AND ", "ASC " } },
			{ "status = Done and pr", { "priority", "project" } },
			{ "status = Done order by pri", { "priority" } },
		}) do
			assert.same(case[2], complete(case[1]), case[1])
		end
	end)

	it("uses the fields Jira returns and quotes names with spaces", function()
		cached = {
			visibleFieldNames = {
				{ value = "Story Points", displayName = "Story Points", operators = { "=", ">" }, types = {} },
			},
		}
		local complete = open()

		assert.same({ '"Story Points"' }, complete("sto"))
		assert.same({ "= ", "> " }, complete('"Story Points" '))
	end)
end)
