local client = require("atlas.providers.linear.client")
local completion = require("atlas.providers.linear.completion")
local issues_api = require("atlas.issues.providers.linear.api.issues")

describe("Linear completion", function()
	it("mentions organization users by display name and caches them", function()
		local queries = 0
		stub(client, "graphql", function(_, _, done)
			queries = queries + 1
			done({
				users = {
					nodes = {
						{ id = "u1", name = "Avery Stone", displayName = "avery" },
						{ id = "" },
					},
				},
			})
		end)
		local items
		for _ = 1, 2 do
			completion.users.complete({ provider = "linear" }, "", function(result, err)
				assert.is_nil(err)
				items = result
			end)
		end
		assert.equal(1, queries)
		assert.same({
			{ label = "@Avery Stone", insert_text = "@avery", filter_text = "Avery Stone avery", detail = "avery" },
		}, items)
		assert.equal("@avery", completion.users.format_mention({ id = "u1", name = "Avery", username = "avery" }))
		assert.is_nil(completion.users.format_mention({ id = "u1", name = "Avery" }))
	end)

	it("completes issues of the issue's team as linked references", function()
		local views = {}
		stub(issues_api, "list_issues", function(view, _, done)
			views[#views + 1] = view
			done({
				items = {
					{
						key = "ROB-12",
						title = "Login fails",
						url = "https://linear.app/acme/issue/ROB-12/login-fails",
						icon = { icon = "progress", hl_group = "hl_progress" },
					},
				},
			})
		end)
		local issues = completion.issues
		local items
		issues.complete({ provider = "linear", issue = { key = "ROB-1" } }, "", function(result, err)
			assert.is_nil(err)
			items = result
		end)
		assert.same({ team = { key = { eq = "ROB" } } }, views[1].filter)
		assert.same({
			{
				label = "ROB-12 Login fails",
				icon = "progress",
				icon_hl = "hl_progress",
				insert_text = "[ROB-12](https://linear.app/acme/issue/ROB-12/login-fails)",
				filter_text = "ROB-12 Login fails",
			},
		}, items)

		issues.complete({ provider = "linear", project = "ENG" }, "", function() end)
		assert.same({ team = { key = { eq = "ENG" } } }, views[2].filter)

		issues.complete({ provider = "linear" }, "", function(result, err)
			assert.is_nil(result)
			assert.equal("Linear issue completion requires a team", err)
		end)
		assert.equal(2, #views)
	end)
end)
