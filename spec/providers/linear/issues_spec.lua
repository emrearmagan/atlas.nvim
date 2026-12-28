local api_name = "atlas.issues.providers.linear.api.issues"
local client_name = "atlas.providers.linear.client"

describe("Linear issues", function()
	local previous_api, previous_client
	local api, calls, cache

	local function raw_issue(key)
		return { id = key .. "-uuid", identifier = key, title = key .. " title", description = "Details" }
	end

	local function respond(index, ...)
		local nodes = {}
		for _, key in ipairs({ ... }) do
			table.insert(nodes, raw_issue(key))
		end
		calls[index].done({ issues = { nodes = nodes } }, nil)
	end

	before_each(function()
		previous_api = package.loaded[api_name]
		previous_client = package.loaded[client_name]
		calls = {}
		cache = {}
		package.loaded[client_name] = {
			graphql = function(query, variables, done)
				local call = { query = query, variables = variables, done = done, handle = { cancel = function() end } }
				table.insert(calls, call)
				return call.handle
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

	it("passes native filters and pagination as variables and preserves cancellation", function()
		local filter = { team = { key = { eq = "ENG" } }, assignee = { isMe = { eq = true } } }
		local result, failure
		local handle = api.list_issues({ filter = filter, order_by = "updatedAt", include_archived = true }, {
			pagelen = 20,
			cursor = "previous-page",
		}, function(page, err)
			result, failure = page, err
		end)

		assert.same({
			filter = filter,
			first = 20,
			after = "previous-page",
			orderBy = "updatedAt",
			includeArchived = true,
		}, calls[1].variables)
		assert.is_truthy(calls[1].query:find("issues(filter: $filter", 1, true))
		assert.equal(calls[1].handle, handle)
		calls[1].done({
			issues = { nodes = { raw_issue("ENG-42") }, pageInfo = { hasNextPage = true, endCursor = "next-page" } },
			workflowStates = {
				nodes = {
					{ name = "Done", type = "completed", position = 3 },
					{ name = "In Progress", type = "started", position = 2 },
					{ name = "Todo", type = "unstarted", position = 1 },
					{ name = "To do", type = "unstarted", position = 4 },
				},
			},
		}, nil)
		assert.is_nil(failure)
		assert.equal("ENG-42", result.items[1].key)
		assert.equal("next-page", result.next_cursor)
		assert.same({
			{ id = "unstarted", name = "Todo" },
			{ id = "started", name = "In Progress" },
			{ id = "completed", name = "Done" },
		}, result.statuses)
	end)

	it("uses text search without interpolating search terms into GraphQL", function()
		local term = 'login "quoted" \\ backslash'
		local result
		api.list_issues({ search = term, filter = { priority = { eq = 1 } } }, { pagelen = 10 }, function(page)
			result = page
		end)

		assert.is_truthy(calls[1].query:find("searchIssues(term: $term", 1, true))
		assert.is_nil(calls[1].query:find(term, 1, true))
		assert.equal(term, calls[1].variables.term)
		assert.same({ priority = { eq = 1 } }, calls[1].variables.filter)
		calls[1].done({
			searchIssues = { nodes = { raw_issue("ENG-5") }, pageInfo = { hasNextPage = false, endCursor = "last" } },
		}, nil)
		assert.equal("ENG-5", result.items[1].key)
		assert.is_nil(result.next_cursor)
	end)

	it("omits empty filters so Neovim does not encode them as JSON arrays", function()
		api.list_issues({ filter = {} }, { pagelen = 10 }, function() end)
		assert.is_nil(calls[1].variables.filter)
	end)

	it("fetches missing references in one request, keeps input order and skips unknown keys", function()
		local result, failure
		local handle = api.fetch_by_refs(
			{ { key = "ENG-1" }, { key = "ENG-404" }, { key = "ENG-2" } },
			nil,
			function(issues, err)
				result, failure = issues, err
			end
		)
		assert.equal(1, #calls)
		assert.truthy(handle)
		assert.same({ ids = { "ENG-1", "ENG-404", "ENG-2" }, first = 3 }, calls[1].variables)
		assert.is_truthy(calls[1].query:find("issues(filter: { id: { in: $ids } }", 1, true))
		respond(1, "ENG-2", "ENG-1")
		assert.is_nil(failure)
		assert.same(
			{ "ENG-1", "ENG-2" },
			vim.tbl_map(function(issue)
				return issue.key
			end, result)
		)
	end)

	it("splits references past Linear's page limit across requests", function()
		local refs = {}
		for index = 1, 251 do
			refs[index] = { key = "ENG-" .. index }
		end
		local result
		api.fetch_by_refs(refs, nil, function(issues)
			result = issues
		end)
		assert.equal(2, #calls)
		-- requests.all starts them in any order
		table.sort(calls, function(a, b)
			return a.variables.first > b.variables.first
		end)
		assert.equal(250, calls[1].variables.first)
		assert.same({ ids = { "ENG-251" }, first = 1 }, calls[2].variables)
		respond(2, "ENG-251")
		assert.is_nil(result)
		respond(1, "ENG-1")
		assert.same(
			{ "ENG-1", "ENG-251" },
			vim.tbl_map(function(issue)
				return issue.key
			end, result)
		)
	end)

	it("subscribes and unsubscribes the viewer and drops the cached issue", function()
		local memory_cache = require("atlas.core.memory_cache")
		local subscribed, failure
		memory_cache.set("linear:issue:ROB-2", {}, 60)
		api.set_subscription("ROB-2", true, function(value, err)
			subscribed, failure = value, err
		end)
		assert.same({ id = "ROB-2" }, calls[1].variables)
		assert.is_truthy(calls[1].query:find("issueSubscribe(id: $id)", 1, true))
		calls[1].done({ issueSubscribe = { success = true, issue = { subscribers = { nodes = { { id = "me" } } } } } })
		assert.is_true(subscribed)
		assert.is_nil(memory_cache.get("linear:issue:ROB-2"))

		-- Linear keeps the assignee subscribed and still reports success.
		api.set_subscription("ROB-2", false, function(value, err)
			subscribed, failure = value, err
		end)
		calls[2].done({ issueUnsubscribe = { success = true, issue = { subscribers = { nodes = { { id = "me" } } } } } })
		assert.is_true(subscribed)
		assert.is_nil(failure)

		api.set_subscription("ROB-2", false, function(value, err)
			subscribed, failure = value, err
		end)
		assert.is_truthy(calls[3].query:find("issueUnsubscribe(id: $id)", 1, true))
		calls[3].done({ issueUnsubscribe = { success = false } }, nil)
		assert.is_nil(subscribed)
		assert.equal("Failed to update Linear subscription", failure)
	end)
end)
