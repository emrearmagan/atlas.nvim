-- https://linear.app/developers/graphql

local M = {}

local json = require("atlas.core.json")
local requests = require("atlas.core.requests")
local service = require("atlas.providers.linear.client")
local mapper = require("atlas.issues.providers.linear.api.mapper")

local HISTORY_QUERY = [[
query AtlasLinearHistory($id: String!, $after: String) {
  issue(id: $id) {
    history(first: 100, after: $after) {
      nodes {
        createdAt updatedAt
        actor { id name displayName }
        botActor { id name userDisplayName }
        fromTitle toTitle
        fromState { id name type } toState { id name type }
        fromAssignee { id name } toAssignee { id name }
        addedLabels { name } removedLabels { name }
        fromProjectMilestone { name } toProjectMilestone { name }
        fromCycle { name number } toCycle { name number }
        fromPriority toPriority fromEstimate toEstimate fromDueDate toDueDate
        fromProject { name } toProject { name }
        fromParent { identifier } toParent { identifier }
      }
      pageInfo { hasNextPage endCursor }
    }
  }
}
]]

---@param issue Issue
---@param opts IssuesFetchOpts|nil
---@param on_done fun(entries: IssueActivityEntry[]|nil, err: string|nil)
---@return AtlasRequestScope|nil
function M.fetch(issue, opts, on_done)
	opts = opts or {}
	-- Under "linear:issue" so issue mutations, which clear that prefix, drop it too.
	local cache_key = "linear:issue:" .. issue.key .. ":history"
	if not opts.force_refresh then
		local cached, found = service.get_cache(cache_key)
		if found then
			on_done(cached, nil)
			return nil
		end
	end

	local scope = requests.new()
	local nodes = {}
	local function fetch_page(after)
		scope.run(function(done)
			return service.graphql(HISTORY_QUERY, { id = issue.key, after = after }, done, {
				action = "Fetch issue history",
				issue_key = issue.key,
			})
		end, function(data, err)
			if err then
				on_done(nil, err)
				return
			end
			local connection = json.safe_table(json.safe_table(json.safe_table(data).issue).history)
			vim.list_extend(nodes, json.safe_table(connection.nodes))
			local page_info = json.safe_table(connection.pageInfo)
			local cursor = json.safe_str(page_info.endCursor)
			if page_info.hasNextPage == true and cursor then
				fetch_page(cursor)
				return
			end
			local entries = mapper.to_history(nodes)
			service.set_cache(cache_key, entries)
			on_done(entries, nil)
		end)
	end
	fetch_page(nil)
	return scope
end

return M
