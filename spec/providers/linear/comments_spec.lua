local api_name = "atlas.issues.providers.linear.api.comments"
local client_name = "atlas.providers.linear.client"

describe("Linear comments", function()
	local previous_api, previous_client
	local api, calls, cache
	local issue = { key = "ROB-1", reporter = { id = "u-alice", name = "Alice" } }

	local function page(nodes, next_cursor)
		return {
			issue = {
				id = "issue-uuid",
				url = "https://linear.app/rob/issue/ROB-1",
				description = "Issue body",
				createdAt = "2026-01-01T00:00:00Z",
				creator = { id = "u-alice", name = "Alice", displayName = "alice" },
				comments = {
					nodes = nodes,
					pageInfo = { hasNextPage = next_cursor ~= nil, endCursor = next_cursor or vim.NIL },
				},
			},
		}
	end

	before_each(function()
		previous_api = package.loaded[api_name]
		previous_client = package.loaded[client_name]
		calls = {}
		cache = {}
		package.loaded[client_name] = {
			graphql = function(query, variables, done)
				table.insert(calls, { query = query, variables = variables, done = done })
				return { cancel = function() end }
			end,
			get_cache = function(key)
				return cache[key], cache[key] ~= nil
			end,
			set_cache = function(key, value)
				cache[key] = value
			end,
		}
		package.loaded[api_name] = nil
		api = require(api_name)
	end)

	after_each(function()
		package.loaded[api_name] = previous_api
		package.loaded[client_name] = previous_client
	end)

	it("pages through comments, nests replies and names bot authors", function()
		local result, failure
		api.fetch_conversation(issue, { force_refresh = true }, function(conversation, err)
			result, failure = conversation, err
		end)

		assert.same({ id = "ROB-1" }, calls[1].variables)
		calls[1].done(
			page({
				{
					id = "c1",
					body = "Root",
					url = "https://linear.app/rob/issue/ROB-1#comment-c1",
					createdAt = "2026-01-02T00:00:00Z",
					parent = vim.NIL,
					user = { id = "u-alice", name = "Alice", displayName = "alice" },
					botActor = vim.NIL,
				},
			}, "cursor-1"),
			nil
		)
		assert.same({ id = "ROB-1", after = "cursor-1" }, calls[2].variables)
		calls[2].done(
			page({
				{
					id = "c2",
					body = "Reply from GitHub",
					createdAt = "2026-01-03T00:00:00Z",
					parent = { id = "c1" },
					user = vim.NIL,
					botActor = { id = vim.NIL, name = "GitHub", userDisplayName = vim.NIL },
				},
			}),
			nil
		)

		assert.is_nil(failure)
		assert.same({
			id = "issue-uuid",
			url = "https://linear.app/rob/issue/ROB-1",
			author = { id = "u-alice", name = "Alice", username = "alice" },
			author_roles = { "Author" },
			body = "Issue body",
			created_at = "2026-01-01T00:00:00Z",
		}, result.description)
		assert.same({}, result.activities)
		assert.equals(2, #result.comments)
		local root, reply = result.comments[1], result.comments[2]
		assert.same({ "Author" }, root.author_roles)
		assert.equals("https://linear.app/rob/issue/ROB-1#comment-c1", root.url)
		assert.is_nil(root.parent_id)
		assert.equals("c1", root.thread_id)
		assert.equals("c1", reply.parent_id)
		assert.equals("c1", reply.thread_id)
		assert.same({ id = "GitHub", name = "GitHub", username = "GitHub" }, reply.author)
		assert.is_nil(reply.author_roles)
		assert.equals(result, cache["linear:comments:ROB-1"])
	end)

	it("returns the cached conversation unless a refresh is forced", function()
		cache["linear:comments:ROB-1"] = { comments = {}, activities = {} }
		local result
		api.fetch_conversation(issue, nil, function(conversation)
			result = conversation
		end)
		assert.equals(cache["linear:comments:ROB-1"], result)
		assert.equals(0, #calls)
	end)

	it("reports request errors", function()
		local result, failure
		api.fetch_conversation(issue, { force_refresh = true }, function(conversation, err)
			result, failure = conversation, err
		end)
		calls[1].done(nil, "boom")
		assert.is_nil(result)
		assert.equals("boom", failure)
	end)

	it("replies to the thread root and drops cached comments and issues", function()
		local memory_cache = require("atlas.core.memory_cache")
		memory_cache.set("linear:comments:ROB-1", {}, 60)
		memory_cache.set("linear:issue:ROB-1", {}, 60)
		local reply = { id = "c2", parent_id = "c1", thread_id = "c1" }
		local created
		api.add_comment(issue, "Hi", { parent = reply }, function(comment)
			created = comment
		end)

		assert.is_truthy(calls[1].query:find("commentCreate(input: $input)", 1, true))
		assert.same({ input = { issueId = "ROB-1", body = "Hi", parentId = "c1" } }, calls[1].variables)
		calls[1].done({
			commentCreate = {
				success = true,
				comment = { id = "c3", body = "Hi", createdAt = "now", parent = { id = "c1" }, user = { id = "u-bob" } },
			},
		}, nil)
		assert.equals("c3", created.id)
		assert.equals("c1", created.parent_id)
		assert.is_nil(memory_cache.get("linear:comments:ROB-1"))
		assert.is_nil(memory_cache.get("linear:issue:ROB-1"))
	end)

	it("edits a comment and keeps its reactions", function()
		local reactions = { { name = "heart", count = 1 } }
		local updated
		api.edit_comment(issue, { id = "c1", reactions = reactions }, "New", function(comment)
			updated = comment
		end)
		assert.same({ id = "c1", input = { body = "New" } }, calls[1].variables)
		calls[1].done({ commentUpdate = { success = true, comment = { id = "c1", body = "New" } } }, nil)
		assert.equals("New", updated.body)
		assert.equals(reactions, updated.reactions)
	end)

	it("fails when a mutation does not succeed", function()
		local created, failure
		api.add_comment(issue, "Hi", nil, function(comment, err)
			created, failure = comment, err
		end)
		assert.same({ input = { issueId = "ROB-1", body = "Hi" } }, calls[1].variables)
		calls[1].done({ commentCreate = { success = false } }, nil)
		assert.is_nil(created)
		assert.equals("Failed to save Linear comment", failure)

		local ok
		api.delete_comment(issue, { id = "c1" }, function(value, err)
			ok, failure = value, err
		end)
		assert.same({ id = "c1" }, calls[2].variables)
		calls[2].done({ commentDelete = { success = true } }, nil)
		assert.is_true(ok)
		assert.is_nil(failure)
	end)
end)
