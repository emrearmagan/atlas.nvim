local icons = require("atlas.ui.shared.icons")
local presentation = require("atlas.issues.ui.presentation")
local ui_utils = require("atlas.ui.shared.utils")
local utils = require("atlas.issues.ui.layouts.utils")

local M = {}

M.github = {
	{
		key = "name",
		name = "Issue",
		min_width = 42,
		can_grow = true,
		---@param issue GitHubIssue
		value = function(issue, _, prefix)
			local icon, icon_hl = utils.state_icon(issue.status_category)
			if issue.is_pinned then
				icon, icon_hl = icons.get("pin")
			end

			return utils.title(issue, prefix, icon, icon_hl, string.format("#%d", issue.number))
		end,
	},
	{
		key = "comments",
		name = icons.get("comment"),
		min_width = 2,
		can_grow = false,
		value = function(issue)
			return tostring(tonumber(issue.comment_count) or 0), "AtlasTextMuted"
		end,
	},
	{
		key = "assignee",
		name = icons.get("user") .. " Assignee",
		min_width = 10,
		max_width = 22,
		can_grow = false,
		value = utils.assignee,
	},
	{
		key = "reporter",
		name = icons.get("user") .. " Reporter",
		min_width = 10,
		max_width = 22,
		can_grow = false,
		value = utils.reporter,
	},
	{
		key = "created",
		name = icons.get("created"),
		can_grow = false,
		value = function(issue)
			return ui_utils.relative_time(issue.created_at), "AtlasTextMuted"
		end,
	},
	{
		key = "updated",
		name = icons.get("updated"),
		can_grow = false,
		value = function(issue)
			return ui_utils.relative_time(issue.updated_at), "AtlasTextMuted"
		end,
	},
	{
		key = "status",
		name = " Status",
		can_grow = false,
		value = function(issue, opts)
			return utils.status(issue, opts, utils.state_chip_hl(issue.status_category))
		end,
	},
}

M.gitea = M.github
M.forgejo = M.github

M.gitlab = {
	{
		key = "name",
		name = "Issue",
		min_width = 42,
		can_grow = true,
		---@param issue GitLabIssue
		value = function(issue, _, prefix)
			local icon, icon_hl = utils.state_icon(issue.status_category)
			return utils.title(issue, prefix, icon, icon_hl, string.format("#%d", issue.iid))
		end,
	},
	{
		key = "assignee",
		name = icons.get("user") .. " Assignee",
		min_width = 10,
		max_width = 22,
		can_grow = false,
		value = utils.assignee,
	},
	{
		key = "reporter",
		name = icons.get("user") .. " Reporter",
		min_width = 10,
		max_width = 22,
		can_grow = false,
		value = utils.reporter,
	},
	{
		key = "status",
		name = " Status",
		can_grow = false,
		value = function(issue, opts)
			return utils.status(issue, opts, utils.state_chip_hl(issue.status_category))
		end,
	},
}

M.jira = {
	{
		key = "name",
		name = "Issue",
		min_width = 42,
		can_grow = true,
		---@param issue JiraIssue
		value = function(issue, _, prefix)
			local icon, icon_hl = utils.type_icon(issue)
			local suffix = {}
			if issue.priority and issue.priority ~= "" then
				local priority, priority_hl = icons.get(issue.priority, "priority")
				table.insert(suffix, { text = priority, hl = priority_hl })
			end
			table.insert(suffix, { text = utils.due_text(issue) })

			return utils.title(issue, prefix, icon, icon_hl, issue.key, presentation.issue_hl(issue.key), suffix)
		end,
	},
	{
		key = "assignee",
		name = icons.get("user") .. " Assignee",
		min_width = 10,
		max_width = 22,
		can_grow = false,
		value = utils.assignee,
	},
	{
		key = "reporter",
		name = icons.get("user") .. " Reporter",
		min_width = 10,
		max_width = 22,
		can_grow = false,
		value = utils.reporter,
	},
	{
		key = "status",
		name = " Status",
		can_grow = false,
		value = function(issue, opts)
			return utils.status(issue, opts, presentation.status_hl(issue.status_id))
		end,
	},
}

M.linear = M.jira

M.azure = {
	{
		key = "name",
		name = "Issue",
		min_width = 42,
		can_grow = true,
		value = function(issue, _, prefix)
			local icon, icon_hl = utils.type_icon(issue)
			return utils.title(issue, prefix, icon, icon_hl, issue.key)
		end,
	},
	{
		key = "assignee",
		name = icons.get("user") .. " Assignee",
		min_width = 10,
		max_width = 22,
		can_grow = false,
		value = utils.assignee,
	},
	{
		key = "reporter",
		name = icons.get("user") .. " Reporter",
		min_width = 10,
		max_width = 22,
		can_grow = false,
		value = utils.reporter,
	},
	{
		key = "status",
		name = " Status",
		can_grow = false,
		value = function(issue, opts)
			return utils.status(issue, opts, presentation.status_hl(issue.status_id))
		end,
	},
}

M.default = {
	{
		key = "name",
		name = "Issue",
		min_width = 42,
		can_grow = true,
		value = function(issue, _, prefix)
			return utils.title(issue, prefix, "", nil, issue.key or "")
		end,
	},
	{
		key = "assignee",
		name = icons.get("user") .. " Assignee",
		min_width = 10,
		max_width = 22,
		can_grow = false,
		value = utils.assignee,
	},
	{
		key = "reporter",
		name = icons.get("user") .. " Reporter",
		min_width = 10,
		max_width = 22,
		can_grow = false,
		value = utils.reporter,
	},
	{
		key = "status",
		name = " Status",
		can_grow = false,
		value = function(issue, opts)
			return utils.status(issue, opts)
		end,
	},
}

return M
