local api_name = "atlas.issues.providers.linear.api.history"
local client_name = "atlas.providers.linear.client"
local mapper = require("atlas.issues.providers.linear.api.mapper")

local ALICE = { id = "u-alice", name = "Alice", displayName = "alice" }

---@param fields table IssueHistory fields besides actor and date
local function node(fields)
	return vim.tbl_extend("keep", fields, { createdAt = "2026-01-02T00:00:00Z", actor = ALICE, botActor = vim.NIL })
end

---@param fields table
---@return { kind: string, label: string|nil, body: string|nil }[]
local function map(fields)
	return vim.tbl_map(function(entry)
		return { kind = entry.kind, label = entry.label, body = entry.body }
	end, mapper.to_history_entries(node(fields)))
end

describe("Linear history mapper", function()
	it("maps the actor and date", function()
		local entries = mapper.to_history_entries(node({ fromTitle = "Old", toTitle = "New" }))
		assert.same({ id = "u-alice", name = "Alice", username = "alice" }, entries[1].actor)
		assert.equals("2026-01-02T00:00:00Z", entries[1].date)

		entries =
			mapper.to_history_entries(node({ fromTitle = "Old", toTitle = "New", updatedAt = "2026-01-02T00:04:00Z" }))
		assert.equals("2026-01-02T00:04:00Z", entries[1].date)
	end)

	it("names a bot actor", function()
		local entries = mapper.to_history_entries(node({
			actor = vim.NIL,
			botActor = { id = "bot-1", name = "GitHub", userDisplayName = vim.NIL },
			fromTitle = "Old",
		}))
		assert.equals("GitHub", entries[1].actor.name)
	end)

	it("maps label changes", function()
		assert.same(
			{
				{ kind = "labeled", label = "added label: Bug, Feature" },
				{ kind = "unlabeled", label = "removed label: Improvement" },
			},
			map({
				addedLabels = { { name = "Bug" }, { name = "Feature" } },
				removedLabels = { { name = "Improvement" } },
			})
		)
	end)

	it("maps assignee changes", function()
		assert.same(
			{ { kind = "assigned", label = "assigned Bob" } },
			map({ fromAssignee = ALICE, toAssignee = { name = "Bob" } })
		)
		assert.same(
			{ { kind = "unassigned", label = "unassigned Alice" } },
			map({ fromAssignee = ALICE, toAssignee = vim.NIL })
		)
	end)

	it("maps a title change", function()
		assert.same(
			{ { kind = "renamed", label = "renamed", body = "Old -> New" } },
			map({ fromTitle = "Old", toTitle = "New" })
		)
	end)

	it("maps state changes", function()
		local backlog = { id = "s1", name = "Backlog", type = "backlog" }
		local started = { id = "s2", name = "In Progress", type = "started" }
		local done = { id = "s3", name = "Done", type = "completed" }
		local canceled = { id = "s4", name = "Canceled", type = "canceled" }
		assert.same(
			{ { kind = "other", label = "changed status", body = "Backlog -> In Progress" } },
			map({ fromState = backlog, toState = started })
		)
		assert.same(
			{ { kind = "closed", label = "closed", body = "In Progress -> Done" } },
			map({ fromState = started, toState = done })
		)
		assert.same(
			{ { kind = "closed", label = "closed", body = "In Progress -> Canceled" } },
			map({ fromState = started, toState = canceled })
		)
		assert.same(
			{ { kind = "reopened", label = "reopened", body = "Done -> Backlog" } },
			map({ fromState = done, toState = backlog })
		)
	end)

	it("maps milestone and cycle changes", function()
		assert.same(
			{ { kind = "milestoned", label = "added milestone: Beta" } },
			map({ fromProjectMilestone = vim.NIL, toProjectMilestone = { name = "Beta" } })
		)
		assert.same(
			{ { kind = "demilestoned", label = "removed milestone: Beta" } },
			map({ fromProjectMilestone = { name = "Beta" } })
		)
		assert.same(
			{ { kind = "milestoned", label = "added cycle: Cycle 3" } },
			map({ toCycle = { name = vim.NIL, number = 3 } })
		)
		assert.same(
			{ { kind = "demilestoned", label = "removed cycle: Sprint" } },
			map({ fromCycle = { name = "Sprint", number = 1 } })
		)
	end)

	it("maps priority, estimate, project, parent and due date as other", function()
		assert.same(
			{
				{ kind = "other", label = "changed priority", body = "No priority -> High" },
				{ kind = "other", label = "changed estimate", body = "None -> 3" },
				{ kind = "other", label = "changed project", body = "None -> Atlas" },
				{ kind = "other", label = "changed parent", body = "ROB-1 -> None" },
				{ kind = "other", label = "changed due date", body = "None -> 2027-01-15" },
			},
			map({
				fromPriority = 0,
				toPriority = 2,
				fromEstimate = vim.NIL,
				toEstimate = 3,
				toProject = { name = "Atlas" },
				fromParent = { identifier = "ROB-1" },
				toDueDate = "2027-01-15",
			})
		)
	end)

	it("skips nodes without a mapped change", function()
		assert.same({}, map({ fromPriority = vim.NIL, toPriority = vim.NIL }))
	end)
end)

describe("Linear history", function()
	local previous_api, previous_client
	local api, calls, cache
	local issue = { key = "ROB-1" }

	local function page(nodes, next_cursor)
		return {
			issue = {
				history = {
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

	it("pages through the history and lists it oldest first", function()
		local result, failure
		api.fetch(issue, { force_refresh = true }, function(entries, err)
			result, failure = entries, err
		end)

		assert.same({ id = "ROB-1" }, calls[1].variables)
		calls[1].done(
			page({ node({ fromTitle = "B", toTitle = "C" }), node({ fromTitle = "A", toTitle = "B" }) }, "c1"),
			nil
		)
		assert.same({ id = "ROB-1", after = "c1" }, calls[2].variables)
		calls[2].done(page({ node({ toAssignee = ALICE }) }), nil)

		assert.is_nil(failure)
		assert.same(
			{ "assigned Alice", "A -> B", "B -> C" },
			vim.tbl_map(function(entry)
				return entry.body or entry.label
			end, result)
		)
		assert.equals(result, cache["linear:issue:ROB-1:history"])
	end)

	it("serves the cache unless forced", function()
		cache["linear:issue:ROB-1:history"] = { { kind = "other" } }
		local result
		api.fetch(issue, nil, function(entries)
			result = entries
		end)
		assert.same({ { kind = "other" } }, result)
		assert.equals(0, #calls)
	end)

	it("reports request errors", function()
		local result, failure
		api.fetch(issue, { force_refresh = true }, function(entries, err)
			result, failure = entries, err
		end)
		calls[1].done(nil, "boom")
		assert.is_nil(result)
		assert.equals("boom", failure)
	end)
end)
