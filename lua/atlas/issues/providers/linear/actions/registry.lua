local actions = require("atlas.issues.actions")
local icons = require("atlas.ui.shared.icons")
local issues_api = require("atlas.issues.providers.linear.api.issues")
local metadata = require("atlas.issues.providers.linear.api.metadata")
local notify = require("atlas.core.notify")
local picker = require("atlas.ui.picker")

---@type AtlasIssueAction[]
local ACTIONS = {}

---@param action AtlasIssueAction
local function register(action)
	table.insert(ACTIONS, action)
end

---@param context AtlasIssueActionContext
---@return boolean, string|nil
local function has_issue(context)
	return context.issue ~= nil, "No issue selected"
end

---@param context AtlasIssueActionContext
---@param on_select fun(team: LinearTeam)
---@param done fun(result: IssuesActionResult|nil, err: string|nil)
local function with_team(context, on_select, done)
	local issue = context.issue
	---@cast issue LinearIssue|nil
	if issue and issue.team and issue.team.id then
		on_select(issue.team)
		return
	end
	notify.loading("Loading teams...")
	metadata.list_teams(function(teams, err)
		if not teams then
			err = err or "Unable to load teams"
			notify.error(err)
			done(nil, err)
			return
		end
		notify.clear()
		if #teams == 1 then
			on_select(teams[1])
			return
		end
		picker.select({
			title = "Team",
			items = teams,
			format_item = function(team)
				return team.key .. " - " .. team.name
			end,
			on_select = function(team)
				if team then
					on_select(team)
				else
					done(nil, nil)
				end
			end,
		})
	end)
end

register({
	id = "edit_issue",
	label = "Edit Issue",
	icon = icons.get("edit", "actions"),
	is_available = has_issue,
	run = function(context, done)
		local issue = assert(context.issue)
		---@cast issue LinearIssue
		return require("atlas.issues.providers.linear.ui.editor").edit(issue, function(updated, err)
			if updated then
				notify.success("Updated " .. updated.key, { timeout = 1200 })
			end
			done(updated and { issue_key = updated.key } or nil, err)
		end)
	end,
})

register({
	id = "create_issue",
	label = "Create Issue",
	icon = icons.get("create", "actions"),
	run = function(context, done)
		with_team(context, function(team)
			require("atlas.issues.providers.linear.ui.editor").open(team, function(issue, err)
				if issue then
					notify.success("Created " .. issue.key, { timeout = 1200 })
				end
				done(issue and { issue_key = issue.key } or nil, err)
			end)
		end, done)
	end,
})

register({
	id = "delete_issue",
	label = "Delete Issue",
	icon = icons.get("delete", "actions"),
	confirm = function(context)
		return string.format("Move issue %s to the trash?", assert(context.issue).key)
	end,
	is_available = has_issue,
	run = function(context, done)
		local issue = assert(context.issue)
		issues_api.delete_issue(issue.key, function(ok, err)
			if not ok then
				notify.error(err)
				done(nil, err)
				return
			end
			notify.success("Issue moved to trash", { timeout = 1200 })
			done({ issue_key = issue.key, removed = true }, nil)
		end)
	end,
})

register(actions.manage_templates)
register(actions.browse_issue)
register(actions.copy_issue_key)
register(actions.copy_issue_url)

return ACTIONS
