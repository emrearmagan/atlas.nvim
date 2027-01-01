local M = {}

local service = require("atlas.providers.jira.client")
local normalizer = require("atlas.issues.providers.jira.api.mapper")
local url_encode = require("atlas.core.utils").url_encode
local request_scope = require("atlas.core.requests")

---@param project_key string
---@param callback fun(sprints: { id: string, name: string }[]|nil, err: string|nil)
---@return AtlasRequestScope
local function get_sprints(project_key, callback)
	local requests = request_scope.new()
	requests.run(function(done)
		return service.request(
			"GET",
			"/rest/agile/1.0/board?type=scrum,simple&projectKeyOrId=" .. url_encode(project_key),
			nil,
			done,
			{ action = "Fetch boards", project_key = project_key }
		)
	end, function(boards, err)
		-- Just the first board for now. Company-managed projects could have more I guess, but one has been enough so far (for me :))
		local board = boards and (boards.values or {})[1]
		if err or not boards then
			callback(nil, err or "Empty response")
			return
		elseif not board then
			callback({}, nil)
			return
		end

		requests.run(function(done)
			return service.request(
				"GET",
				string.format("/rest/agile/1.0/board/%s/sprint?state=active,future", board.id),
				nil,
				done,
				{ action = "Fetch sprints", board_id = board.id }
			)
		end, function(sprints, sprints_err)
			if sprints_err or not sprints then
				callback(nil, sprints_err or "Empty response")
				return
			end
			callback(
				vim.tbl_map(function(sprint)
					return { id = tostring(sprint.id), name = tostring(sprint.name) }
				end, sprints.values or {}),
				nil
			)
		end)
	end)
	return requests
end

---@param requests AtlasRequestScope
---@param project_key string
---@param fields table<string, JiraField>
---@param callback fun(fields: table<string, JiraField>|nil, err: string|nil)
local function add_sprint_options(requests, project_key, fields, callback)
	local sprint_fields = vim.tbl_filter(function(field)
		return field.kind == "sprint"
	end, vim.tbl_values(fields))
	if #sprint_fields == 0 then
		callback(fields, nil)
		return
	end

	requests.run(function(done)
		return get_sprints(project_key, done)
	end, function(sprints, err)
		if not sprints then
			callback(nil, err or "Unable to load sprints")
			return
		end
		for _, field in ipairs(sprint_fields) do
			field.options = sprints
		end
		callback(fields, nil)
	end)
end

---@param project_key string
---@param issue_type_id string
---@param callback fun(fields: table<string, JiraField>|nil, err: string|nil)
---@return AtlasRequestScope
function M.get_create_fields(project_key, issue_type_id, callback)
	local endpoint =
		string.format("/issue/createmeta/%s/issuetypes/%s", url_encode(project_key), url_encode(issue_type_id))
	local requests = request_scope.new()
	local fields = {}
	local function fetch(start_at)
		requests.run(function(done)
			return service.request(
				"GET",
				string.format("%s?startAt=%d&maxResults=100", endpoint, start_at),
				nil,
				done,
				{ action = "Fetch create fields", project_key = project_key, issue_type_id = issue_type_id }
			)
		end, function(result, err)
			if err or not result then
				callback(nil, err or "Empty response")
				return
			end

			local raw_fields = (service.is_server() and result.values or result.fields) or {}
			for _, raw in ipairs(raw_fields) do
				fields[raw.fieldId] = normalizer.to_field(raw.fieldId, raw, raw.defaultValue)
			end
			local next_start = start_at + #raw_fields
			if #raw_fields > 0 and result.isLast ~= true and next_start < result.total then
				fetch(next_start)
			else
				add_sprint_options(requests, project_key, fields, callback)
			end
		end)
	end
	fetch(0)
	return requests
end

---@param project_key string
---@param issue_key string
---@param callback fun(fields: table<string, JiraField>|nil, err: string|nil)
---@return AtlasRequestScope
function M.get_edit_fields(project_key, issue_key, callback)
	local endpoint = string.format("/issue/%s?expand=editmeta&fields=*all", issue_key)
	local requests = request_scope.new()
	requests.run(function(done)
		return service.request("GET", endpoint, nil, done, { action = "Fetch edit fields", issue_key = issue_key })
	end, function(result, err)
		if err or not result then
			callback(nil, err or "Empty response")
			return
		end

		local values = result.fields or {}
		local fields = {}
		for field_id, raw in pairs((result.editmeta or {}).fields or {}) do
			fields[field_id] = normalizer.to_field(field_id, raw, values[field_id])
		end
		add_sprint_options(requests, project_key, fields, callback)
	end)
	return requests
end

return M
