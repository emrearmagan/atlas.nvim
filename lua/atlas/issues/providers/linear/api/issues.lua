local M = {}

local service = require("atlas.providers.linear.client")
local mapper = require("atlas.issues.providers.linear.api.mapper")
local json = require("atlas.core.json")
local request_scope = require("atlas.core.requests")

local ISSUE_FIELDS = [[
  id identifier title url
  createdAt updatedAt completedAt canceledAt dueDate estimate priority priorityLabel
  state { id name type color }
  assignee { id name displayName }
  creator { id name displayName }
  parent { identifier title }
  team { id key name } project { id name }
  cycle { id name number }
]]

local DETAIL_FIELDS = ISSUE_FIELDS
	.. [[
    description
    projectMilestone { name }
    labels(first: 100) { nodes { id name color } }
    reactions { id emoji user { id name displayName isMe } }
    subscribers(filter: { isMe: { eq: true } }) { nodes { id } }
]]

local LIST_QUERY = string.format(
	[[
query AtlasLinearIssues($filter: IssueFilter, $first: Int!, $after: String, $orderBy: PaginationOrderBy, $includeArchived: Boolean) {
  issues(filter: $filter, first: $first, after: $after, orderBy: $orderBy, includeArchived: $includeArchived) {
    nodes { %s }
    pageInfo { hasNextPage endCursor }
  }
  workflowStates(first: 250) { nodes { name type position } }
}
]],
	ISSUE_FIELDS
)

local SEARCH_QUERY = string.format(
	[[
query AtlasLinearSearchIssues($term: String!, $filter: IssueFilter, $first: Int!, $after: String, $orderBy: PaginationOrderBy, $includeArchived: Boolean) {
  searchIssues(term: $term, filter: $filter, first: $first, after: $after, orderBy: $orderBy, includeArchived: $includeArchived) {
    nodes { %s }
    pageInfo { hasNextPage endCursor }
  }
  workflowStates(first: 250) { nodes { name type position } }
}
]],
	ISSUE_FIELDS
)

local ISSUE_QUERY = string.format(
	[[
query AtlasLinearIssue($id: String!) {
  issue(id: $id) { %s }
}
]],
	DETAIL_FIELDS
)

-- The id comparator also matches identifiers such as "ROB-1"; includeArchived keeps parity with issue(id:).
local ISSUES_BY_KEY_QUERY = string.format(
	[[
query AtlasLinearIssuesByKey($ids: [ID!], $first: Int!) {
  issues(filter: { id: { in: $ids } }, first: $first, includeArchived: true) { nodes { %s } }
}
]],
	ISSUE_FIELDS
)

local CREATE_ISSUE_MUTATION = string.format(
	[[
mutation AtlasLinearCreateIssue($input: IssueCreateInput!) {
  issueCreate(input: $input) { issue { %s } }
}
]],
	ISSUE_FIELDS
)

local UPDATE_ISSUE_MUTATION = string.format(
	[[
mutation AtlasLinearUpdateIssue($id: String!, $input: IssueUpdateInput!) {
  issueUpdate(id: $id, input: $input) { issue { %s } }
}
]],
	ISSUE_FIELDS
)

local DELETE_ISSUE_MUTATION = [[
mutation AtlasLinearDeleteIssue($id: String!) {
  issueDelete(id: $id) { success }
}
]]

local SUBSCRIPTION_MUTATION = [[
mutation AtlasLinearSubscription($id: String!) {
  %s(id: $id) { issue { subscribers(filter: { isMe: { eq: true } }) { nodes { id } } } }
}
]]

-- Linear rejects pages larger than this.
local MAX_PAGE = 250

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
	local cache_key = "linear:issues:" .. vim.json.encode(variables)
	if not opts.force_refresh then
		local cached, found = service.get_cache(cache_key)
		if found then
			on_done(cached, nil)
			return nil
		end
	end
	return service.graphql(searching and SEARCH_QUERY or LIST_QUERY, variables, function(data, err)
		if err then
			on_done({ items = {} }, err)
			return
		end
		data = json.safe_table(data)
		local connection = json.safe_table(data[searching and "searchIssues" or "issues"])
		local page_info = json.safe_table(connection.pageInfo)
		local page = {
			items = mapper.to_issues_list(connection.nodes),
			next_cursor = page_info.hasNextPage == true and json.safe_str(page_info.endCursor) or nil,
			statuses = mapper.to_statuses(json.safe_table(data.workflowStates).nodes),
		}
		service.set_cache(cache_key, page)
		on_done(page, nil)
	end, { action = "List issues" })
end

---@param refs IssueRef[]
---@param opts IssuesFetchOpts|nil
---@param on_done fun(issues: LinearIssue[], err: string|nil)
---@return AtlasRequestScope|nil
function M.fetch_by_refs(refs, opts, on_done)
	local keys = vim.tbl_map(function(ref)
		return ref.key
	end, refs)
	local cache_key = "linear:issues:refs:" .. table.concat(keys, ",")
	if not (opts and opts.force_refresh) then
		local cached, found = service.get_cache(cache_key)
		if found then
			on_done(cached, nil)
			return nil
		end
	end

	local scope = request_scope.new()
	local starts = {}
	for first = 1, #keys, MAX_PAGE do
		local ids = vim.list_slice(keys, first, math.min(first + MAX_PAGE - 1, #keys))
		table.insert(starts, function(done)
			return service.graphql(ISSUES_BY_KEY_QUERY, { ids = ids, first = #ids }, done, { action = "Fetch issues" })
		end)
	end
	scope.all(starts, function(results, errors)
		local by_key = {}
		for index = 1, #starts do
			if errors[index] then
				on_done({}, errors[index])
				return
			end
			local nodes = json.safe_table(json.safe_table(results[index]).issues).nodes
			for _, issue in ipairs(mapper.to_issues_list(nodes)) do
				by_key[issue.key] = issue
			end
		end
		local issues = {}
		for _, key in ipairs(keys) do
			table.insert(issues, by_key[key])
		end
		service.set_cache(cache_key, issues)
		on_done(issues, nil)
	end)
	return scope
end

---@param ref IssueRef
---@param opts IssuesFetchOpts|nil
---@param on_done fun(details: LinearIssueDetails|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_issue(ref, opts, on_done)
	local cache_key = "linear:issue:" .. ref.key
	if not (opts and opts.force_refresh) then
		local cached, found = service.get_cache(cache_key)
		if found then
			on_done(cached, nil)
			return nil
		end
	end
	return service.graphql(ISSUE_QUERY, { id = ref.key }, function(data, err)
		if err then
			on_done(nil, err)
			return
		end
		local details = mapper.to_issue_details(json.safe_table(data).issue)
		service.set_cache(cache_key, details)
		on_done(details, nil)
	end, { action = "Fetch issue", issue_key = ref.key })
end

---@param query string
---@param variables table
---@param field "issueCreate"|"issueUpdate"
---@param on_done fun(issue: LinearIssue|nil, err: string|nil)
---@return { cancel: fun() }|nil
local function mutate_issue(query, variables, field, on_done)
	return service.graphql(query, variables, function(data, err)
		if err then
			on_done(nil, err)
			return
		end
		local issue = mapper.to_issue(json.safe_table(json.safe_table(data)[field]).issue)
		if not issue then
			on_done(nil, "Linear did not return the issue")
			return
		end
		on_done(issue, nil)
	end, { action = field == "issueCreate" and "Create issue" or "Update issue", issue_key = variables.id })
end

---@param input table IssueCreateInput
---@param on_done fun(issue: LinearIssue|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.create_issue(input, on_done)
	return mutate_issue(CREATE_ISSUE_MUTATION, { input = input }, "issueCreate", on_done)
end

---@param key string
---@param input table IssueUpdateInput
---@param on_done fun(issue: LinearIssue|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.update_issue(key, input, on_done)
	return mutate_issue(UPDATE_ISSUE_MUTATION, { id = key, input = input }, "issueUpdate", on_done)
end

---Moves the issue to Linear's trash, where it can be restored for 30 days.
---@param key string
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.delete_issue(key, on_done)
	return service.graphql(DELETE_ISSUE_MUTATION, { id = key }, function(_, err)
		if err then
			on_done(false, err)
			return
		end
		on_done(true, nil)
	end, { action = "Delete issue", issue_key = key })
end

---Returns the subscription state Linear reports afterwards: it keeps the assignee subscribed and
---answers issueUnsubscribe with success anyway.
---@param key string
---@param subscribe boolean
---@param on_done fun(subscribed: boolean|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.set_subscription(key, subscribe, on_done)
	local field = subscribe and "issueSubscribe" or "issueUnsubscribe"
	return service.graphql(string.format(SUBSCRIPTION_MUTATION, field), { id = key }, function(data, err)
		if err then
			on_done(nil, err)
			return
		end
		local issue = json.safe_table(json.safe_table(json.safe_table(data)[field]).issue)
		on_done(#json.safe_table(json.safe_table(issue.subscribers).nodes) > 0, nil)
	end, { action = subscribe and "Subscribe to issue" or "Unsubscribe from issue", issue_key = key })
end

return M
