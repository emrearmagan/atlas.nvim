local M = {}
---@cast M AtlasNotificationsCapability

local json = require("atlas.core.json")
local client = require("atlas.providers.linear.client")

local CACHE_KEY = "linear:notifications"
local ISSUE_PREFIX = "issue:"

local NOTIFICATIONS_QUERY = [[
query AtlasNotifications {
  notifications(first: 100) {
    nodes {
      __typename id type readAt createdAt
      ... on IssueNotification { issue { id identifier title url } }
    }
  }
}
]]

local MARK_READ_MUTATION = [[
mutation AtlasNotificationMarkRead($input: NotificationEntityInput!, $readAt: DateTime!) {
  notificationMarkReadAll(input: $input, readAt: $readAt) { success }
}
]]

local ARCHIVE_MUTATION = [[
mutation AtlasNotificationArchive($input: NotificationEntityInput!) {
  notificationArchiveAll(input: $input) { success }
}
]]

---@param type_name string
---@return string
local function humanize(type_name)
	return (
		type_name
			:gsub("^issue", "")
			:gsub("%u", function(c)
				return " " .. c:lower()
			end)
			:gsub("^%s+", "")
	)
end

---@param raw table
---@return AtlasNotification
local function normalize(raw)
	local issue = json.safe_table(raw.issue)
	local identifier = json.safe_str(issue.identifier)
	local reason = humanize(json.safe_str(raw.type) or "")
	local created_at = json.safe_str(raw.createdAt)

	if raw.__typename == "IssueNotification" and json.safe_str(issue.id) then
		local subtitle_parts = {}
		if identifier then
			table.insert(subtitle_parts, identifier)
		end
		if reason ~= "" then
			table.insert(subtitle_parts, reason)
		end
		return {
			id = ISSUE_PREFIX .. issue.id,
			title = json.safe_str(issue.title) or identifier or "",
			subtitle = table.concat(subtitle_parts, "  "),
			timestamp = created_at,
			kind = "issue",
			unread = json.nilify(raw.readAt) == nil,
			url = json.safe_str(issue.url),
		}
	end

	return {
		id = tostring(raw.id or ""),
		title = (reason:gsub("^%l", string.upper)),
		timestamp = created_at,
		unread = json.nilify(raw.readAt) == nil,
	}
end

-- Linear's inbox shows one row per issue, so issue notifications are grouped like GitHub threads:
-- the newest one gives the row, and the row is unread while any of them is.
---@param nodes table[]
---@return AtlasNotification[]
local function to_notifications(nodes)
	local notifications = {}
	local by_id = {}
	for _, raw in ipairs(nodes) do
		local notification = normalize(json.safe_table(raw))
		local existing = by_id[notification.id]
		if existing then
			existing.unread = existing.unread or notification.unread
		else
			by_id[notification.id] = notification
			table.insert(notifications, notification)
		end
	end
	return notifications
end

---@param id string
---@return table
local function entity_input(id)
	local issue_id = id:match("^" .. ISSUE_PREFIX .. "(.+)$")
	return issue_id and { issueId = issue_id } or { id = id }
end

---@param field string
---@param mutation string
---@param variables table
---@param action string
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
local function mutate(field, mutation, variables, action, on_done)
	return client.graphql(mutation, variables, function(result, err)
		if err then
			on_done(false, err)
			return
		end
		if json.safe_table(json.safe_table(result)[field]).success ~= true then
			on_done(false, "Linear did not apply the change")
			return
		end
		on_done(true, nil)
	end, { action = action })
end

---@param opts { force_refresh: boolean|nil }|nil
---@param on_done fun(notifications: AtlasNotification[]|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch(opts, on_done)
	if not (opts and opts.force_refresh) then
		local cached, ok = client.get_cache(CACHE_KEY)
		if ok then
			on_done(cached, nil)
			return nil
		end
	end

	return client.graphql(NOTIFICATIONS_QUERY, nil, function(result, err)
		if err then
			on_done(nil, err)
			return
		end
		local connection = json.safe_table(json.safe_table(result).notifications)
		local notifications = to_notifications(json.safe_table(connection.nodes))
		client.set_cache(CACHE_KEY, notifications, 60)
		on_done(notifications, nil)
	end, { action = "Fetch notifications" })
end

---@param id string
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.mark_read(id, on_done)
	return mutate(
		"notificationMarkReadAll",
		MARK_READ_MUTATION,
		{ input = entity_input(id), readAt = os.date("!%Y-%m-%dT%H:%M:%SZ") },
		"Mark notification read",
		on_done
	)
end

---@param id string
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.mark_done(id, on_done)
	return mutate(
		"notificationArchiveAll",
		ARCHIVE_MUTATION,
		{ input = entity_input(id) },
		"Mark notification done",
		on_done
	)
end

return M
