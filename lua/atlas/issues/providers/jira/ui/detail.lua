---@type IssuesProviderDetail
local M = {}

local config = require("atlas.config")
local icons = require("atlas.ui.shared.icons")
local highlights = require("atlas.ui.highlights")
local utils = require("atlas.ui.shared.utils")
local helper = require("atlas.issues.ui.presentation")
local spinner = require("atlas.ui.components.spinner")

---@param issue JiraIssue
---@param display "chip"|"table"
---@return boolean
local function has_fields(issue, display)
	local project_key = issue.project and issue.project.key or issue.key:match("^([^-]+)-")
	for _, field in pairs((config.options.issues.jira.project_config[project_key] or {}).fields or {}) do
		if (field.display or "chip") == display then
			return true
		end
	end
	return false
end

-- Header fields

---@param issue Issue
---@param details IssueDetails|nil
---@param loading boolean
---@return IssuesDetailHeaderField[]
function M.header_fields(issue, details, loading)
	---@cast issue JiraIssue
	local user_icon = icons.get("user")
	local priority = tostring(issue.priority or "-")
	local priority_icon, priority_hl = icons.get(priority, "priority")
	local priority_text = string.format("%s %s", priority_icon, priority)
	local assignee_name = issue.assignee and helper.person_name(issue.assignee) or "Unassigned"
	local reporter_name = helper.person_name(issue.reporter)

	local fields = {
		{
			label = "Status",
			value = tostring(issue.status or "Unknown"),
			hl = helper.status_hl(issue.status_id),
		},
		{
			label = "Priority",
			value = priority_text,
			hl = priority_hl,
		},
		{ label = "Assignee", value = assignee_name, hl = helper.person_hl(assignee_name) },
		{
			label = "Reporter",
			value = string.format("%s %s", user_icon, reporter_name),
			hl = helper.person_hl(reporter_name),
		},
	}

	if loading then
		if has_fields(issue, "table") then
			table.insert(fields, {
				label = "Fields",
				value = spinner.with_text("Loading..."),
				hl = "AtlasTextMuted",
			})
		end
	elseif details then
		---@cast details JiraIssueDetails
		for _, field in ipairs(details.custom_fields) do
			if field.display == "table" then
				table.insert(fields, {
					label = field.name,
					value = field.formatted,
					hl = field.hl_group or "Normal",
				})
			end
		end
	end

	return fields
end

-- Chips

---@param issue Issue
---@param details IssueDetails|nil
---@param loading boolean
---@return IssuesDetailChip[]
function M.chips(issue, details, loading)
	---@cast issue JiraIssue
	local chips = {}

	local parent_key = issue.parent and issue.parent.key or nil
	if parent_key then
		table.insert(chips, {
			label = string.format("%s %s", icons.get("branch"), parent_key),
			hl = "AtlasJiraChipParent",
		})
	end

	local sp = issue.story_points
	if sp ~= nil then
		table.insert(chips, {
			label = string.format("%s %s", icons.provider_icon("jira", "issues"), sp),
			hl = "AtlasJiraChipStoryPoints",
		})
	end

	local due = utils.format_date(issue.duedate)
	if due ~= "" then
		table.insert(chips, {
			label = string.format("%s %s", icons.get("created"), due),
			hl = "AtlasJiraChipDueDate",
		})
	end

	if loading then
		if has_fields(issue, "chip") then
			table.insert(chips, { label = spinner.with_text("Loading..."), hl = "AtlasTextMuted" })
		end
	elseif details then
		---@cast details JiraIssueDetails
		local count = #details.attachments
		if count > 0 then
			table.insert(chips, {
				label = string.format(
					"%s %d %s",
					icons.get("file"),
					count,
					count == 1 and "attachment" or "attachments"
				),
				hl = "AtlasJiraChipAttachments",
			})
		end

		for _, field in ipairs(details.custom_fields) do
			if field.display == "chip" then
				table.insert(chips, {
					label = field.formatted,
					hl = field.hl_group and highlights.chip_from_group(field.hl_group) or "AtlasChipActive",
				})
			end
		end
	end

	return chips
end

-- Tabs

---@return IssuesDetailTabDefinition[]
function M.tabs()
	local overview_icon = icons.get("overview")
	local conversation_icon = icons.get("conversation")
	local activity_icon = icons.get("activity")
	return {
		{
			key = "overview",
			label = "Overview",
			icon = { icon = overview_icon },
			mod = require("atlas.issues.providers.jira.ui.overview"),
		},
		{
			key = "conversation",
			label = "Conversation",
			icon = { icon = conversation_icon },
			mod = require("atlas.issues.ui.detail.tabs.conversation"),
		},
		{
			key = "activity",
			label = "History",
			icon = { icon = activity_icon },
			mod = require("atlas.issues.ui.detail.tabs.activity"),
		},
	}
end

return M
