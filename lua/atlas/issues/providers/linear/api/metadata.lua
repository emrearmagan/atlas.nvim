local M = {}

local service = require("atlas.providers.linear.client")
local json = require("atlas.core.json")
local mapper = require("atlas.issues.providers.linear.api.mapper")
local requests = require("atlas.core.requests")
local linear_mapper = require("atlas.providers.linear.mapper")

---@param cache_key string
---@param query string
---@param variables table
---@param on_done fun(items: table[]|nil, err: string|nil)
---@return AtlasRequestScope|nil
local function fetch_all(cache_key, query, variables, on_done)
	cache_key = "linear:metadata:" .. cache_key
	local cached, found = service.get_cache(cache_key)
	if found then
		on_done(cached, nil)
		return nil
	end
	local scope = requests.new()
	local items = {}
	local function fetch_page(after)
		scope.run(function(done)
			return service.graphql(query, vim.tbl_extend("force", variables, { after = after }), done, {
				action = "Fetch issue metadata",
			})
		end, function(data, err)
			if err then
				on_done(nil, err)
				return
			end
			data = json.safe_table(data)
			local connection = json.safe_table(json.safe_table(data.team or data).items)
			vim.list_extend(items, json.safe_table(connection.nodes))
			local page_info = json.safe_table(connection.pageInfo)
			local cursor = json.safe_str(page_info.endCursor)
			if page_info.hasNextPage == true and cursor then
				fetch_page(cursor)
				return
			end
			service.set_cache(cache_key, items)
			on_done(items, nil)
		end)
	end
	fetch_page(nil)
	return scope
end

---@param team_id string
---@param field string
---@param selection string
---@param on_done fun(items: table[]|nil, err: string|nil)
---@return AtlasRequestScope|nil
local function team_items(team_id, field, selection, on_done)
	local query = string.format(
		[[query AtlasLinearTeamMetadata($id: String!, $after: String) {
  team(id: $id) {
    items: %s(first: 100, after: $after, includeArchived: false) {
      nodes { %s }
      pageInfo { hasNextPage endCursor }
    }
  }
}]],
		field,
		selection
	)
	return fetch_all(field .. ":" .. team_id, query, { id = team_id }, on_done)
end

---@param on_done fun(teams: LinearTeam[]|nil, err: string|nil)
---@return AtlasRequestScope|nil
function M.list_teams(on_done)
	return fetch_all(
		"teams",
		[[query AtlasLinearTeams($after: String) {
  items: teams(first: 100, after: $after, includeArchived: false) {
    nodes { id key name }
    pageInfo { hasNextPage endCursor }
  }
}]],
		{},
		on_done
	)
end

---@param team_id string
---@param on_done fun(states: LinearState[]|nil, err: string|nil)
---@return AtlasRequestScope|nil
function M.list_states(team_id, on_done)
	return team_items(team_id, "states", "id name type color position", function(items, err)
		on_done(items and mapper.sort_states(items), err)
	end)
end

---Workflow states as transitions: any state of the team is a valid target.
---@param team_id string
---@param on_done fun(transitions: IssueTransition[]|nil, err: string|nil)
---@return AtlasRequestScope|nil
function M.list_transitions(team_id, on_done)
	return M.list_states(team_id, function(states, err)
		on_done(states and mapper.to_transitions(states), err)
	end)
end

---@param team_id string
---@param on_done fun(members: AtlasUser[]|nil, err: string|nil)
---@return AtlasRequestScope|nil
function M.list_members(team_id, on_done)
	return team_items(team_id, "members", "id name displayName", function(items, err)
		if not items then
			on_done(nil, err)
			return
		end
		local members = {}
		for _, item in ipairs(items) do
			table.insert(members, linear_mapper.to_user(item))
		end
		on_done(members, nil)
	end)
end

---@param team_id string
---@param on_done fun(projects: LinearProject[]|nil, err: string|nil)
---@return AtlasRequestScope|nil
function M.list_projects(team_id, on_done)
	return team_items(team_id, "projects", "id name", on_done)
end

---@param team_id string
---@param on_done fun(labels: LinearLabel[]|nil, err: string|nil)
---@return AtlasRequestScope|nil
function M.list_labels(team_id, on_done)
	return fetch_all(
		"labels:" .. team_id,
		[[query AtlasLinearLabels($filter: IssueLabelFilter!, $after: String) {
  items: issueLabels(filter: $filter, first: 100, after: $after, includeArchived: false) {
    nodes { id name color }
    pageInfo { hasNextPage endCursor }
  }
}]],
		{
			filter = {
				isGroup = { eq = false },
				["or"] = { { team = { id = { eq = team_id } } }, { team = { null = true } } },
			},
		},
		on_done
	)
end

return M
