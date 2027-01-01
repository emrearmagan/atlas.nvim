local M = {}
local adf = require("atlas.formats.adf.to_markdown")
local config = require("atlas.config")
local highlights = require("atlas.ui.highlights")
local icons = require("atlas.ui.shared.icons")
local helper = require("atlas.issues.ui.presentation")
local json = require("atlas.core.json")
local jira_mapper = require("atlas.providers.jira.mapper")
local logger = require("atlas.core.logger")

---@type table<string, IssueStatusCategory>
local STATUS_CATEGORIES = { new = "todo", indeterminate = "in_progress", done = "done" }

---@param raw any
---@return AtlasUser|nil
local function normalize_issue_user(raw)
	local user = jira_mapper.to_user(raw)
	if user and user.id ~= "" and user.name ~= "" then
		return user
	end
end

---@param raw_project any Decoded API value.
---@return JiraIssueProject|nil
function M.to_project(raw_project)
	if type(raw_project) ~= "table" then
		return nil
	end

	local id = raw_project.id and tostring(raw_project.id) or ""
	local key = raw_project.key and tostring(raw_project.key) or ""
	local name = raw_project.name and tostring(raw_project.name) or ""
	local self = raw_project.self and tostring(raw_project.self) or ""
	if id == "" or key == "" or name == "" or self == "" then
		return nil
	end

	local raw_category = raw_project.projectCategory
	local category = nil
	if type(raw_category) == "table" then
		local category_id = raw_category.id and tostring(raw_category.id) or ""
		local category_name = raw_category.name and tostring(raw_category.name) or ""
		if category_id ~= "" and category_name ~= "" then
			category = {
				id = category_id,
				name = category_name,
				self = raw_category.self and tostring(raw_category.self) or nil,
				description = raw_category.description and tostring(raw_category.description) or nil,
			}
		end
	end

	return {
		id = id,
		key = key,
		name = name,
		self = self,
		category = category,
	}
end

---@param name string|nil
---@return AtlasIconStyle
local function issue_type_icon(name)
	local key = tostring(name or ""):lower()
	local style = config.options.issues.jira.issue_types[key]
	if style then
		return { icon = style.icon or icons.get("issue"), hl_group = style.hl_group or "AtlasTextMuted" }
	end

	return {
		icon = icons.get("issue"),
		hl_group = highlights.dynamic_for(key ~= "" and ("jira-issue-type:" .. key) or nil) or "AtlasTextMuted",
	}
end

---@param raw_type any Decoded API value.
---@return IssueType|nil
function M.to_issue_type(raw_type)
	if type(raw_type) ~= "table" then
		return nil
	end

	local id = raw_type.id and tostring(raw_type.id) or ""
	local name = raw_type.name and tostring(raw_type.name) or ""
	if id == "" or name == "" then
		return nil
	end

	return {
		id = id,
		name = name,
		icon = issue_type_icon(name),
		description = raw_type.description and tostring(raw_type.description) or nil,
		subtask = raw_type.subtask == true,
	}
end

---@param obj any Decoded API value.
---@param key string
---@param subkey string|nil
---@return any
local function safe_get(obj, key, subkey)
	obj = json.nilify(obj)
	if type(obj) ~= "table" then
		return nil
	end
	local val = json.nilify(obj[key])
	if subkey then
		if type(val) ~= "table" then
			return nil
		end
		return json.nilify(val[subkey])
	end
	return val
end

---@param raw_status any Decoded API value.
---@return string|nil, string|nil, IssueStatusCategory|nil
local function extract_status(raw_status)
	raw_status = json.nilify(raw_status)
	if type(raw_status) ~= "table" then
		return nil, nil, nil
	end

	local name = safe_get(raw_status, "name")
	local id = raw_status.id and tostring(raw_status.id) or nil
	return name, id, STATUS_CATEGORIES[safe_get(raw_status, "statusCategory", "key")]
end

---@param raw_parent any Decoded API value.
---@return IssueRef|nil
local function extract_parent(raw_parent)
	raw_parent = json.nilify(raw_parent)
	if type(raw_parent) ~= "table" or not raw_parent.key then
		return nil
	end

	local pf = json.safe_table(raw_parent.fields)
	return {
		key = tostring(raw_parent.key),
		title = json.safe_str(pf.summary),
	}
end

---@param value any
---@return string
local function extract_description(value)
	value = json.nilify(value)
	if type(value) == "table" then
		return adf.to_markdown(value)
	end
	return json.safe_str(value) or ""
end

---@param raw table
---@param sp_field string|nil
---@param base_url string
---@return JiraIssue
function M.to_issue(raw, sp_field, base_url)
	local fields = json.safe_table(raw.fields)
	local status, status_id, status_category = extract_status(safe_get(fields, "status"))
	local issue_type = M.to_issue_type(safe_get(fields, "issuetype"))
	local key = tostring(raw.key or "")

	return {
		id = raw.id,
		key = key,
		url = base_url .. "/browse/" .. key,
		title = tostring(fields.summary or ""),
		project = M.to_project(safe_get(fields, "project")),
		status = status,
		status_id = status_id,
		status_category = status_category,
		type = issue_type,
		icon = issue_type and issue_type.icon,
		priority = safe_get(fields, "priority", "name"),
		assignee = normalize_issue_user(safe_get(fields, "assignee")),
		reporter = normalize_issue_user(safe_get(fields, "reporter")),
		story_points = sp_field and tonumber(fields[sp_field]) or nil,
		duedate = json.safe_str(fields.duedate),
		parent = extract_parent(safe_get(fields, "parent")),
		created_at = json.safe_str(fields.created),
		updated_at = json.safe_str(fields.updated),
		closed_at = json.safe_str(fields.resolutiondate),
	}
end

---@param value any
---@return string|nil
local function to_text(value)
	value = json.nilify(value)
	if type(value) ~= "table" then
		return json.safe_str(value)
	elseif value.type == "doc" then
		return adf.to_markdown(value)
	elseif vim.islist(value) then
		local parts = {}
		for _, item in ipairs(value) do
			parts[#parts + 1] = to_text(item)
		end
		return table.concat(parts, ", ")
	end
	return json.safe_str(value.displayName or value.value or value.name or value.id)
end

---@param kind string|nil
---@param value any
---@return JiraFieldValue|nil
local function to_field_value(kind, value)
	value = json.nilify(value)
	if kind == "sprint" then
		local open = vim.tbl_filter(function(sprint)
			return type(sprint) == "table" and sprint.state ~= "closed"
		end, json.safe_table(value))
		local sprint = open[#open]
		return sprint and { label = tostring(sprint.name), value = tonumber(sprint.id) } or nil
	end

	local label = vim.trim(to_text(value) or "")
	if label == "" then
		return nil
	elseif kind == "select" then
		value = { id = json.safe_str(value.id) }
	elseif kind == "multi_select" then
		value = vim.tbl_map(function(option)
			return { id = json.safe_str(option.id) }
		end, value)
	end
	return { label = label, value = value }
end

---@param id string
---@param meta { name?: string, required?: boolean, schema?: table, allowedValues?: table }
---@param raw any
---@return JiraField
function M.to_field(id, meta, raw)
	local schema = json.safe_table(meta.schema)
	local options = {}
	for _, option in ipairs(json.safe_table(meta.allowedValues)) do
		local option_id = json.safe_str(option.id)
		if option_id then
			table.insert(options, { id = option_id, name = json.safe_str(option.value or option.name) or option_id })
		end
	end

	local kind = nil
	if #options > 0 or schema.type == "option" or schema.items == "option" then
		kind = schema.type == "array" and "multi_select" or "select"
	elseif schema.type == "date" then
		kind = "date"
	elseif schema.type == "array" and schema.items == "string" then
		kind = "labels"
	elseif schema.custom == "com.pyxis.greenhopper.jira:gh-sprint" then
		kind = "sprint"
	elseif
		schema.system == "environment"
		or schema.custom == "com.atlassian.jira.plugin.system.customfieldtypes:textarea"
	then
		kind = "paragraph"
	elseif
		schema.custom == "com.atlassian.jira.plugin.system.customfieldtypes:textfield"
		or schema.custom == "com.atlassian.jira.plugin.system.customfieldtypes:url"
	then
		kind = "text"
	elseif schema.type == "number" then
		kind = "number"
	end

	return {
		id = id,
		name = json.safe_str(meta.name) or id,
		kind = kind,
		required = meta.required == true,
		options = options,
		raw = json.nilify(raw),
		value = to_field_value(kind, raw),
	}
end

---@param issue_key string
---@return AtlasJiraCustomFieldConfig[]
function M.project_fields(issue_key)
	local project_key = issue_key:match("^([^-]+)-")
	return (config.options.issues.jira.projects[project_key] or {}).fields or {}
end

---@param issue_key string
---@param custom_fields table<string, JiraField>
---@return { name: string, label: string, hl_group: string|nil, display: "chip"|"header"|"section" }[]
function M.to_shown_fields(issue_key, custom_fields)
	local shown = {}
	for _, field_config in ipairs(M.project_fields(issue_key)) do
		local field = custom_fields[field_config.id]
		if field and field.value then
			table.insert(shown, {
				name = field.name,
				label = field.value.label,
				hl_group = field_config.hl_group,
				display = field_config.display or "chip",
			})
		end
	end
	return shown
end

---@param raw table
---@param field_configs AtlasJiraCustomFieldConfig[]|nil
---@return JiraIssueDetails
function M.to_issue_details(raw, field_configs)
	local fields = json.safe_table(raw.fields)
	local names = json.safe_table(raw.names)
	local schemas = json.safe_table(raw.schema)
	local custom_fields = {}
	for _, field_config in ipairs(field_configs or {}) do
		local id = field_config.id
		local field = M.to_field(id, { name = field_config.name or names[id], schema = schemas[id] }, fields[id])
		if field_config.format and field.raw ~= nil then
			local ok, text = pcall(field_config.format, field)
			if not ok then
				logger.logerror("Jira field format failed", { field = id, error = text })
			end
			local label = ok and type(text) == "string" and text ~= "" and text or nil
			field.value = label and { label = label, value = field.value and field.value.value } or nil
		end
		custom_fields[id] = field
	end
	local status = extract_status(safe_get(fields, "status"))
	local assignee = normalize_issue_user(safe_get(fields, "assignee"))
	local labels = {}
	for _, name in ipairs(json.safe_table(fields.labels)) do
		if type(name) == "string" and name ~= "" then
			table.insert(labels, { name = name })
		end
	end
	local attachments = {}
	for _, attachment in ipairs(json.safe_table(fields.attachment)) do
		table.insert(attachments, {
			id = json.safe_str(attachment.id),
			filename = json.safe_str(attachment.filename),
			mime_type = json.safe_str(attachment.mimeType),
			size = tonumber(attachment.size) or 0,
			url = json.safe_str(attachment.content),
			author = normalize_issue_user(attachment.author),
			created_at = json.safe_str(attachment.created),
		})
	end
	---@type JiraIssueDetails
	local details = {
		title = json.safe_str(fields.summary),
		description = extract_description(fields.description),
		type = M.to_issue_type(safe_get(fields, "issuetype")),
		status = status,
		priority = safe_get(fields, "priority", "name"),
		reporter = normalize_issue_user(safe_get(fields, "reporter")),
		assignees = assignee and { assignee } or {},
		labels = labels,
		milestone = nil,
		is_subscribed = safe_get(fields, "watches", "isWatching") == true,
		raw_description = json.nilify(fields.description),
		custom_fields = custom_fields,
		attachments = attachments,
	}
	return details
end

---@param raw_issues table[]
---@param sp_field string|nil
---@param base_url string
---@return Issue[]
function M.to_issues_list(raw_issues, sp_field, base_url)
	local out = {}
	for _, raw in ipairs(raw_issues or {}) do
		table.insert(out, M.to_issue(raw, sp_field, base_url))
	end
	return out
end

---@param raw_comment any Decoded API value.
---@param issue_key string
---@param base_url string
---@param reporter_id string|nil
---@return IssueComment|nil
local function normalize_comment(raw_comment, issue_key, base_url, reporter_id)
	if type(raw_comment) ~= "table" then
		return nil
	end

	local parent_id = nil
	if type(raw_comment.parentId) == "number" or type(raw_comment.parentId) == "string" then
		parent_id = raw_comment.parentId
	end

	local author = normalize_issue_user(raw_comment.author)
	local comment_id = tostring(raw_comment.id or "")
	local url = nil
	if base_url ~= "" and issue_key ~= "" and comment_id ~= "" then
		url = string.format("%s/browse/%s?focusedCommentId=%s", base_url, issue_key, comment_id)
	end

	return {
		id = comment_id,
		url = url,
		author = author,
		author_roles = author and author.id == reporter_id and { "Author" } or nil,
		-- Jira cloud returns body as ADF, while Jira server returns it as string
		body = type(raw_comment.body) == "table" and adf.to_markdown(raw_comment.body)
			or type(raw_comment.body) == "string" and raw_comment.body
			or "",
		created_at = raw_comment.created and tostring(raw_comment.created) or "",
		parent_id = parent_id,
	}
end

---@param raw any Decoded API value.
---@param issue_key string
---@param base_url string
---@param reporter_id string|nil
---@return IssueComment[]
function M.to_comments_list(raw, issue_key, base_url, reporter_id)
	local payload = json.safe_table(raw)
	local comments = {}
	for _, raw_comment in ipairs(json.safe_table(payload.comments)) do
		local comment = normalize_comment(raw_comment, issue_key, base_url, reporter_id)
		if comment ~= nil then
			table.insert(comments, comment)
		end
	end
	return comments
end

local FIELD_LABELS = {
	Comment = "a comment",
	issuetype = "issue type",
	timeoriginalestimate = "original estimate",
	timeestimate = "remaining estimate",
	timespent = "time spent",
	WorklogId = "worklog",
	IssueParentAssociation = "parent issue",
}

---@param seconds string|nil
---@return string
local function format_estimate(seconds)
	if seconds == nil or seconds == "" then
		return "0m"
	end
	local value = tonumber(seconds)
	if value == nil then
		return tostring(seconds)
	end
	local hours = math.floor(value / 3600)
	local minutes = math.floor((value % 3600) / 60)
	return hours > 0 and string.format("%dh %dm", hours, minutes) or string.format("%dm", minutes)
end

---@param from_hl string|nil
---@param to_hl string|nil
---@return IssueActivityBodyHlFn|nil
local function arrow_hl(from_hl, to_hl)
	if from_hl == nil and to_hl == nil then
		return nil
	end
	return function(row, _)
		local start_col, end_col = row:find(" -> ", 1, true)
		if not start_col then
			return nil
		end
		local spans = {}
		if from_hl then
			table.insert(spans, { start_col = 0, end_col = start_col - 1, hl_group = from_hl })
		end
		if to_hl then
			table.insert(spans, { start_col = end_col, end_col = #row, hl_group = to_hl })
		end
		return spans
	end
end

---@param raw_item table
---@param actor AtlasUser|nil
---@param date string|nil
---@return IssueActivityEntry
local function activity_from_history_item(raw_item, actor, date)
	local field = json.safe_str(raw_item.field) or ""
	local from = json.safe_str(raw_item.fromString) or json.safe_str(raw_item.from)
	local to = json.safe_str(raw_item.toString) or json.safe_str(raw_item.to)
	local has_from = from ~= nil and vim.trim(from) ~= ""
	local has_to = to ~= nil and vim.trim(to) ~= ""
	local action = (has_from and not has_to) and "deleted" or (not has_from and has_to) and "added" or "updated"
	local body, body_hl

	if field == "description" then
		local old = has_from and vim.trim((from or ""):gsub("%s+", " ")) or ""
		local new = has_to and vim.trim((to or ""):gsub("%s+", " ")) or ""
		if #old > 200 then
			old = old:sub(1, 197) .. "..."
		end
		if #new > 200 then
			new = new:sub(1, 197) .. "..."
		end
		if old ~= "" and new ~= "" then
			body = string.format("%s\n\n↓\n\n%s", old, new)
			body_hl = function(row, row_index)
				if row_index == 1 then
					return { { start_col = 0, end_col = #row, hl_group = "AtlasTextMutedStrikethrough" } }
				end
			end
		elseif old ~= "" then
			body = old
			body_hl = function(row, _)
				return { { start_col = 0, end_col = #row, hl_group = "AtlasTextMutedStrikethrough" } }
			end
		elseif new ~= "" then
			body = new
		end
	elseif field == "assignee" then
		body = string.format("%s -> %s", from or "Unassigned", to or "Unassigned")
		body_hl = arrow_hl(helper.person_hl(from), helper.person_hl(to))
	elseif field == "priority" then
		local from_icon, from_hl = icons.get(from or "", "priority")
		local to_icon, to_hl = icons.get(to or "", "priority")
		body = string.format("%s %s -> %s %s", from_icon, from or "", to_icon, to or "")
		body_hl = arrow_hl(from_hl, to_hl)
	elseif field == "issuetype" then
		local from_icon = issue_type_icon(from)
		local to_icon = issue_type_icon(to)
		body = string.format("%s %s -> %s %s", from_icon.icon, from or "", to_icon.icon, to or "")
		body_hl = arrow_hl(from_icon.hl_group, to_icon.hl_group)
	elseif field == "status" then
		body = string.format("%s -> %s", from or "", to or "")
		body_hl = arrow_hl(helper.status_hl(json.safe_str(raw_item.from)), helper.status_hl(json.safe_str(raw_item.to)))
	elseif field == "timeoriginalestimate" or field == "timeestimate" or field == "timespent" then
		body = string.format("%s -> %s", format_estimate(from), format_estimate(to))
	elseif field == "IssueParentAssociation" then
		local old = has_from and from or "None"
		local new = has_to and to or "None"
		body = string.format("%s -> %s", old, new)
		body_hl = arrow_hl("AtlasJiraKey", "AtlasJiraKey")
	elseif field ~= "Comment" and (has_from or has_to) then
		body = string.format("%s -> %s", from or "", to or "")
	end

	return {
		kind = "other",
		actor = actor,
		date = date,
		label = string.format("%s %s", action, FIELD_LABELS[field] or field),
		body = body,
		body_hl = body_hl,
	}
end

---@param raw any Decoded API value.
---@return IssueActivityEntry[]
function M.to_history(raw)
	local payload = json.safe_table(raw)
	local entries = {}
	for _, raw_entry in ipairs(json.safe_table(payload.values or payload.histories)) do
		local entry = json.safe_table(raw_entry)
		local actor = normalize_issue_user(entry.author)
		local date = entry.created and tostring(entry.created) or nil
		for _, raw_item in ipairs(json.safe_table(entry.items)) do
			local item = json.safe_table(raw_item)
			if next(item) ~= nil then
				table.insert(entries, activity_from_history_item(item, actor, date))
			end
		end
	end

	return entries
end

return M
