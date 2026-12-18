local client_name = "atlas.providers.linear.client"
local notifications_name = "atlas.providers.linear.notifications"

---@param id string
---@param type_name string
---@param read_at string|nil
local function issue_notification(id, type_name, read_at)
	return {
		__typename = "IssueNotification",
		id = id,
		type = type_name,
		readAt = read_at or vim.NIL,
		createdAt = "2026-12-16T10:00:00.000Z",
		issue = {
			id = "uuid-1",
			identifier = "ROB-1",
			title = "Fix login",
			url = "https://linear.app/acme/issue/ROB-1",
		},
	}
end

describe("Linear notifications", function()
	local original_client, original_notifications
	local notifications, calls, cache, response

	before_each(function()
		original_client = package.loaded[client_name]
		original_notifications = package.loaded[notifications_name]
		calls, cache, response = {}, {}, {}
		package.loaded[client_name] = {
			get_cache = function(key)
				return cache[key], cache[key] ~= nil
			end,
			set_cache = function(key, value)
				cache[key] = value
			end,
			graphql = function(query, variables, on_done)
				table.insert(calls, { query = query, variables = variables })
				on_done(response, nil)
			end,
		}
		package.loaded[notifications_name] = nil
		notifications = require(notifications_name)
	end)

	after_each(function()
		package.loaded[client_name] = original_client
		package.loaded[notifications_name] = original_notifications
	end)

	it("groups issue notifications per issue and keeps other notifications as rows", function()
		response = {
			notifications = {
				nodes = {
					issue_notification("n1", "issueCommentMention", "2026-12-16T11:00:00.000Z"),
					issue_notification("n2", "issueAssignedToYou"),
					{
						__typename = "WelcomeMessageNotification",
						id = "n3",
						type = "workspaceWelcome",
						readAt = "2026-12-16T11:00:00.000Z",
						createdAt = "2026-12-15T10:00:00.000Z",
					},
				},
			},
		}

		local result
		notifications.fetch({ force_refresh = true }, function(items)
			result = items
		end)

		assert.are.same({
			{
				id = "issue:uuid-1",
				title = "Fix login",
				subtitle = "ROB-1  comment mention",
				timestamp = "2026-12-16T10:00:00.000Z",
				kind = "issue",
				unread = true,
				url = "https://linear.app/acme/issue/ROB-1",
			},
			{ id = "n3", title = "Workspace welcome", timestamp = "2026-12-15T10:00:00.000Z", unread = false },
		}, result)
		assert.are.equal(result, cache["linear:notifications"])

		notifications.fetch(nil, function() end)
		assert.are.equal(1, #calls)
	end)

	it("marks an issue's notifications read and archives a single notification", function()
		response = { notificationMarkReadAll = { success = true }, notificationArchiveAll = { success = true } }
		local results = {}
		local function collect(ok, err)
			table.insert(results, { ok, err })
		end

		notifications.mark_read("issue:uuid-1", collect)
		notifications.mark_done("n3", collect)

		assert.are.same({ issueId = "uuid-1" }, calls[1].variables.input)
		assert.is_truthy(calls[1].variables.readAt:match("^%d+%-%d+%-%d+T%d+:%d+:%d+Z$"))
		assert.are.same({ input = { id = "n3" } }, calls[2].variables)
		assert.are.same({ { true }, { true } }, results)

		response = { notificationArchiveAll = { success = false } }
		notifications.mark_done("n3", collect)
		assert.are.same({ false, "Linear did not apply the change" }, results[3])
	end)
end)
