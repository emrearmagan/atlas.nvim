---@type IssuesProviderDetail
local M = {}

local icons = require("atlas.ui.shared.icons")
local highlights = require("atlas.ui.highlights")
local helper = require("atlas.issues.ui.presentation")
local utils = require("atlas.ui.shared.utils")

---@param issue Issue
---@param details IssueDetails|nil
---@param _loading boolean
---@return IssuesDetailHeaderField[]
function M.header_fields(issue, details, _loading)
	---@cast issue LinearIssue
	local assignee = details and details.assignees[1] or issue.assignee
	local fields = {
		{ label = "Team", value = issue.team and (issue.team.name ~= "" and issue.team.name or issue.team.key) },
		{ label = "Status", value = issue.status, hl = helper.status_hl(issue.status_id) },
		{ label = "Assignee", value = assignee and assignee.name or "Unassigned", hl = helper.person_hl(assignee) },
		{ label = "Author", value = issue.reporter and issue.reporter.name or "Unknown" },
		{ label = "Project", value = issue.project and issue.project.name },
		{ label = "Cycle", value = issue.cycle and (issue.cycle.name or ("Cycle " .. issue.cycle.number)) },
		{ label = "Priority", value = issue.priority, hl = select(2, icons.get(issue.priority or "", "priority")) },
		{ label = "Estimate", value = issue.story_points and tostring(issue.story_points) },
		{ label = "Due", value = issue.duedate },
		{ label = "Created", value = utils.relative_time_text(issue.created_at), hl = "AtlasTextMuted" },
		{ label = "Updated", value = utils.relative_time_text(issue.updated_at), hl = "AtlasTextMuted" },
	}
	return vim.tbl_filter(function(field)
		return field.value ~= nil and field.value ~= ""
	end, fields)
end

---@param issue Issue
---@param details IssueDetails|nil
---@param _loading boolean
---@return IssuesDetailChip[]
function M.chips(issue, details, _loading)
	local chips = {}
	if issue.parent then
		table.insert(chips, { label = icons.get("branch") .. " " .. issue.parent.key, hl = "AtlasLinearTheme" })
	end
	for _, label in ipairs(details and details.labels or {}) do
		table.insert(chips, { label = label.name, hl = highlights.label(label.color) })
	end
	return chips
end

---@return IssuesDetailTabDefinition[]
function M.tabs()
	local overview_icon, overview_hl = icons.get("overview")
	local conversation_icon, conversation_hl = icons.get("conversation")
	local activity_icon, activity_hl = icons.get("activity")
	return {
		{
			key = "overview",
			label = "Overview",
			icon = { icon = overview_icon, hl_group = overview_hl },
			mod = require("atlas.issues.ui.detail.tabs.overview"),
		},
		{
			key = "conversation",
			label = "Conversation",
			icon = { icon = conversation_icon, hl_group = conversation_hl },
			mod = require("atlas.issues.ui.detail.tabs.conversation"),
		},
		{
			key = "activity",
			label = "History",
			icon = { icon = activity_icon, hl_group = activity_hl },
			mod = require("atlas.issues.ui.detail.tabs.activity"),
		},
	}
end

return M
