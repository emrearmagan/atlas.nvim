local api = require("atlas.issues.providers.linear.api.metadata")
local client = require("atlas.providers.linear.client")

describe("Linear issue metadata", function()
	local calls

	local function page(nodes, cursor)
		return { nodes = nodes, pageInfo = { hasNextPage = cursor ~= nil, endCursor = cursor } }
	end

	before_each(function()
		calls = {}
		stub(client, "graphql", function(_, variables, done)
			table.insert(calls, { variables = vim.deepcopy(variables), done = done })
		end)
	end)

	it("fetches all state pages and sorts them in workflow order", function()
		local result
		api.list_states("team-id", function(items)
			result = items
		end)
		assert.equal("team-id", calls[1].variables.id)
		calls[1].done({ team = { items = page({ { id = "done", type = "completed", position = 0 } }, "next") } }, nil)
		assert.equal("next", calls[2].variables.after)
		calls[2].done({
			team = {
				items = page({
					{ id = "todo-later", type = "unstarted", position = 2 },
					{ id = "todo", type = "unstarted", position = 1 },
				}),
			},
		}, nil)
		assert.equal("todo", result[1].id)
		assert.equal("todo-later", result[2].id)
		assert.equal("done", result[3].id)
	end)
end)
