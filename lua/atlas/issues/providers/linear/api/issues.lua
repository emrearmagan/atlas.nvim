local M = {}

local service = require("atlas.providers.linear.client")
local mapper = require("atlas.issues.providers.linear.api.mapper")
local json = require("atlas.core.json")
local memory_cache = require("atlas.core.memory_cache")
local request_scope = require("atlas.core.requests")

-- shortcut: Linear connections have no totalCount, so comment_count stops at 100; page if that matters.
local ISSUE_FIELDS = [[
  id identifier title url
  createdAt updatedAt completedAt canceledAt dueDate estimate priority priorityLabel
  state { id name type color }
  assignee { id name displayName }
  creator { id name displayName }
  parent { identifier title }
  team { id key name }
  project { id name }
  cycle { id name number }
  comments(first: 100) { nodes { id } }
]]

local LIST_QUERY = [[
query AtlasLinearIssues($filter: IssueFilter, $first: Int!, $after: String, $orderBy: PaginationOrderBy, $includeArchived: Boolean) {
  issues(filter: $filter, first: $first, after: $after, orderBy: $orderBy, includeArchived: $includeArchived) {
    nodes { %s }
    pageInfo { hasNextPage endCursor }
  }
  workflowStates(first: 250) { nodes { name type position } }
}
]]

local SEARCH_QUERY = [[
query AtlasLinearSearchIssues($term: String!, $filter: IssueFilter, $first: Int!, $after: String, $orderBy: PaginationOrderBy, $includeArchived: Boolean) {
  searchIssues(term: $term, filter: $filter, first: $first, after: $after, orderBy: $orderBy, includeArchived: $includeArchived) {
    nodes { %s }
    pageInfo { hasNextPage endCursor }
  }
  workflowStates(first: 250) { nodes { name type position } }
}
]]

local DETAIL_FIELDS = ISSUE_FIELDS
	.. [[
    description
    projectMilestone { name }
    labels(first: 100) { nodes { id name color } }
    reactions { id emoji user { id name displayName isMe } }
    subscribers(filter: { isMe: { eq: true } }) { nodes { id } }
]]

local ISSUE_QUERY = [[
query AtlasLinearIssue($id: String!) {
  issue(id: $id) { %s }
}
]]

-- The id comparator also matches identifiers such as "ROB-1"; includeArchived keeps parity with issue(id:).
local ISSUES_BY_KEY_QUERY = [[
query AtlasLinearIssuesByKey($ids: [ID!], $first: Int!) {
  issues(filter: { id: { in: $ids } }, first: $first, includeArchived: true) { nodes { %s } }
}
]]

-- Linear rejects pages larger than this.
local MAX_PAGE = 250

---@param ref IssueRef
---@param opts IssuesFetchOpts|nil
---@param on_done fun(raw: table|nil, err: string|nil)
---@return { cancel: fun() }|nil
local function fetch_raw_issue(ref, opts, on_done)
	local key = json.safe_str(ref.key) or ""
	if key == "" then
		on_done(nil, "Missing issue key")
		return nil
	end
	local cache_key = "linear:issue:" .. key
	if not (opts and opts.force_refresh) then
		local cached, hit = service.get_cache(cache_key)
		if hit then
			on_done(cached, nil)
			return nil
		end
	end
	return service.graphql(string.format(ISSUE_QUERY, DETAIL_FIELDS), { id = key }, function(data, err)
		if err then
			on_done(nil, err)
			return
		end
		local raw = json.safe_table(data).issue
		if not mapper.to_issue(raw) then
			on_done(nil, "Invalid Linear issue response")
			return
		end
		service.set_cache(cache_key, raw)
		on_done(raw, nil)
	end, { action = "Fetch issue", issue_key = key })
end

---@param view AtlasLinearIssuesViewConfig
---@param opts { force_refresh?: boolean, pagelen: integer, cursor?: string }
---@param on_done fun(page: IssuesPage, err: string|nil)
---@return { cancel: fun() }|nil
function M.list_issues(view, opts, on_done)
	local term = vim.trim(view.search or "")
	local searching = term ~= ""
	local filter = view.filter
	if type(filter) == "table" and next(filter) == nil then
		filter = nil
	end
	local variables = {
		term = searching and term or nil,
		filter = filter,
		first = opts.pagelen or 50,
		after = opts.cursor,
		orderBy = view.order_by,
		includeArchived = view.include_archived == true,
	}
	local encoded, value = pcall(vim.json.encode, variables)
	if not encoded then
		on_done({ items = {} }, "Invalid Linear issue filter: " .. tostring(value))
		return nil
	end
	local cache_key = "linear:issues:" .. value
	if not opts.force_refresh then
		local cached, hit = service.get_cache(cache_key)
		if hit then
			on_done(cached, nil)
			return nil
		end
	end
	local query = string.format(searching and SEARCH_QUERY or LIST_QUERY, ISSUE_FIELDS)
	return service.graphql(query, variables, function(data, err)
		if err then
			on_done({ items = {} }, err)
			return
		end
		local connection = json.nilify(json.safe_table(data)[searching and "searchIssues" or "issues"])
		if type(connection) ~= "table" or type(json.nilify(connection.nodes)) ~= "table" then
			on_done({ items = {} }, "Invalid Linear issues response")
			return
		end
		local page_info = json.safe_table(connection.pageInfo)
		local page = {
			items = mapper.to_issues_list(connection.nodes),
			next_cursor = page_info.hasNextPage == true and json.safe_str(page_info.endCursor) or nil,
			statuses = mapper.to_statuses(json.safe_table(json.safe_table(data).workflowStates).nodes),
		}
		service.set_cache(cache_key, page)
		on_done(page, nil)
	end, { action = "List issues" })
end

---Serves cached refs from the per-issue cache and fetches the rest in one request.
---@param refs IssueRef[]
---@param opts IssuesFetchOpts|nil
---@param on_done fun(issues: LinearIssue[], err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_by_refs(refs, opts, on_done)
	local raws, missing, err = {}, {}, nil
	for _, ref in ipairs(refs) do
		local key = json.safe_str(ref.key) or ""
		if key == "" then
			err = err or "Missing issue key"
		elseif raws[key] == nil then
			local cached, hit
			if not (opts and opts.force_refresh) then
				cached, hit = service.get_cache("linear:issue:" .. key)
			end
			raws[key] = hit and cached or false
			if not hit then
				table.insert(missing, key)
			end
		end
	end

	local function finish()
		---@type LinearIssue[]
		local issues = {}
		for _, ref in ipairs(refs) do
			local issue = mapper.to_issue(raws[json.safe_str(ref.key) or ""] or nil)
			if issue then
				table.insert(issues, issue)
			end
		end
		on_done(issues, err)
	end

	if #missing == 0 then
		finish()
		return nil
	end
	local starts = {}
	for first = 1, #missing, MAX_PAGE do
		local ids = vim.list_slice(missing, first, math.min(first + MAX_PAGE - 1, #missing))
		starts[tostring(first)] = function(done)
			return service.graphql(
				string.format(ISSUES_BY_KEY_QUERY, DETAIL_FIELDS),
				{ ids = ids, first = #ids },
				done,
				{ action = "Fetch issues" }
			)
		end
	end
	local requests = request_scope.new()
	requests.all(starts, function(values, errors)
		local by_identifier = {}
		for first = 1, #missing, MAX_PAGE do
			err = err or errors[tostring(first)]
			local nodes = json.safe_table(json.safe_table(json.safe_table(values[tostring(first)]).issues).nodes)
			for _, raw in ipairs(nodes) do
				local identifier = mapper.to_issue(raw) and json.safe_str(raw.identifier)
				if identifier then
					by_identifier[identifier:upper()] = raw
				end
			end
		end
		-- Refs Linear does not find stay out of the result, like a failed single fetch.
		for _, key in ipairs(missing) do
			local raw = by_identifier[key:upper()]
			if raw then
				service.set_cache("linear:issue:" .. key, raw)
				raws[key] = raw
			end
		end
		finish()
	end)
	return requests
end

---@param ref IssueRef
---@param opts IssuesFetchOpts|nil
---@param on_done fun(details: LinearIssueDetails|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_issue(ref, opts, on_done)
	return fetch_raw_issue(ref, opts, function(raw, err)
		on_done(mapper.to_issue_details(raw), err)
	end)
end

local function clear_cache()
	-- "linear:issue" also matches the "linear:issues:" list pages; conversations hold the description.
	memory_cache.clear_prefix("linear:issue")
	memory_cache.clear_prefix("linear:comments:")
end

---@param query string
---@param variables table
---@param field "issueCreate"|"issueUpdate"
---@param on_done fun(issue: LinearIssue|nil, err: string|nil)
---@return { cancel: fun() }|nil
local function mutate_issue(query, variables, field, on_done)
	return service.graphql(string.format(query, ISSUE_FIELDS), variables, function(data, err)
		if err then
			on_done(nil, err)
			return
		end
		local payload = json.safe_table(json.safe_table(data)[field])
		local issue = mapper.to_issue(payload.issue)
		if payload.success ~= true or not issue then
			on_done(nil, "Failed to save Linear issue")
			return
		end
		clear_cache()
		on_done(issue, nil)
	end, { action = field == "issueCreate" and "Create issue" or "Update issue", issue_key = variables.id })
end

---@param input table IssueCreateInput
---@param on_done fun(issue: LinearIssue|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.create_issue(input, on_done)
	return mutate_issue(
		[[mutation AtlasLinearCreateIssue($input: IssueCreateInput!) {
  issueCreate(input: $input) { success issue { %s } }
}]],
		{ input = input },
		"issueCreate",
		on_done
	)
end

---@param key string
---@param input table IssueUpdateInput
---@param on_done fun(issue: LinearIssue|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.update_issue(key, input, on_done)
	return mutate_issue(
		[[mutation AtlasLinearUpdateIssue($id: String!, $input: IssueUpdateInput!) {
  issueUpdate(id: $id, input: $input) { success issue { %s } }
}]],
		{ id = key, input = input },
		"issueUpdate",
		on_done
	)
end

---Moves the issue to Linear's trash, where it can be restored for 30 days.
---@param key string
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.delete_issue(key, on_done)
	return service.graphql(
		"mutation AtlasLinearDeleteIssue($id: String!) { issueDelete(id: $id) { success } }",
		{ id = key },
		function(data, err)
			if err then
				on_done(false, err)
				return
			end
			if json.safe_table(json.safe_table(data).issueDelete).success ~= true then
				on_done(false, "Failed to delete Linear issue")
				return
			end
			clear_cache()
			on_done(true, nil)
		end,
		{ action = "Delete issue", issue_key = key }
	)
end

---Returns the subscription state Linear reports afterwards: it keeps the assignee subscribed and
---answers issueUnsubscribe with success anyway.
---@param key string
---@param subscribe boolean
---@param on_done fun(subscribed: boolean|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.set_subscription(key, subscribe, on_done)
	local field = subscribe and "issueSubscribe" or "issueUnsubscribe"
	return service.graphql(
		string.format(
			[[mutation AtlasLinearSubscription($id: String!) {
  %s(id: $id) { success issue { subscribers(filter: { isMe: { eq: true } }) { nodes { id } } } }
}]],
			field
		),
		{ id = key },
		function(data, err)
			if err then
				on_done(nil, err)
				return
			end
			local payload = json.safe_table(json.safe_table(data)[field])
			local details = mapper.to_issue_details(payload.issue)
			if payload.success ~= true or not details or details.is_subscribed == nil then
				on_done(nil, "Failed to update Linear subscription")
				return
			end
			memory_cache.delete("linear:issue:" .. key)
			on_done(details.is_subscribed, nil)
		end,
		{ action = subscribe and "Subscribe to issue" or "Unsubscribe from issue", issue_key = key }
	)
end

return M
