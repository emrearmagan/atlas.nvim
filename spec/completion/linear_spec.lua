local modules = {
	"atlas.providers.linear.client",
	"atlas.providers.linear.completion",
	"atlas.providers.linear.completion.users",
	"atlas.providers.linear.completion.issues",
	"atlas.issues.providers.linear.api.issues",
}

describe("Linear completion", function()
	local saved, cache, queries, views, completion

	before_each(function()
		saved, cache, queries, views = {}, {}, {}, {}
		for _, name in ipairs(modules) do
			saved[name] = package.loaded[name]
			package.loaded[name] = nil
		end
		package.loaded[modules[1]] = {
			get_cache = function(key)
				return cache[key], cache[key] ~= nil
			end,
			set_cache = function(key, value)
				cache[key] = value
			end,
			graphql = function(query, _, done)
				queries[#queries + 1] = query
				done({
					users = {
						nodes = {
							{ id = "u1", name = "Avery Stone", displayName = "avery" },
							{ id = "" },
						},
					},
				})
			end,
		}
		package.loaded[modules[5]] = {
			list_issues = function(view, opts, done)
				views[#views + 1] = { view = view, opts = opts }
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
			end,
		}
		completion = require("atlas.providers.linear.completion")
	end)

	after_each(function()
		for _, name in ipairs(modules) do
			package.loaded[name] = saved[name]
		end
	end)

	it("mentions organization users by display name and caches them", function()
		local items
		for _ = 1, 2 do
			completion.users.complete({ provider = "linear" }, "", function(result, err)
				assert.is_nil(err)
				items = result
			end)
		end
		assert.equal(1, #queries)
		assert.same({
			{ label = "@Avery Stone", insert_text = "@avery", filter_text = "Avery Stone avery", detail = "avery" },
		}, items)
		assert.equal("@avery", completion.users.format_mention({ id = "u1", name = "Avery", username = "avery" }))
		assert.is_nil(completion.users.format_mention({ id = "u1", name = "Avery" }))
	end)

	it("completes issues of the issue's team as linked references", function()
		local issues = completion.issues
		local items
		issues.complete({ provider = "linear", issue = { key = "ROB-1" } }, "", function(result, err)
			assert.is_nil(err)
			items = result
		end)
		assert.same({ team = { key = { eq = "ROB" } } }, views[1].view.filter)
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
		assert.same({ team = { key = { eq = "ENG" } } }, views[2].view.filter)
		assert.same({ "#", "ROB-", "ENG-" }, issues.triggers)
		assert.same({ 4, "1", "ROB-" }, { require("atlas.completion").match_trigger("see ROB-1", issues.triggers) })

		issues.complete({ provider = "linear" }, "", function(result, err)
			assert.is_nil(result)
			assert.equal("Linear issue completion requires a team", err)
		end)
		assert.equal(2, #views)
	end)
end)
