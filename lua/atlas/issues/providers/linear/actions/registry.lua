---@alias AtlasLinearIssueActionId
---| AtlasIssueActionId
---| "labels"
---| "priority"
---| "delete_issue"

local actions = require("atlas.issues.actions")
local icons = require("atlas.ui.shared.icons")
local issues_api = require("atlas.issues.providers.linear.api.issues")
local issues_state = require("atlas.issues.state")
local json = require("atlas.core.json")
local metadata = require("atlas.issues.providers.linear.api.metadata")
local notify = require("atlas.core.notify")
local picker = require("atlas.ui.picker")
local users = require("atlas.providers.linear.users")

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
---@return boolean, string|nil
local function has_team(context)
	local issue = context.issue
	---@cast issue LinearIssue|nil
	if not issue then
		return false, "No issue selected"
	end
	return issue.team ~= nil and issue.team.id ~= nil, "Issue has no team"
end

---@param issue LinearIssue
---@param input table IssueUpdateInput
---@param done fun(result: IssuesActionResult|nil, err: string|nil)
local function update(issue, input, done)
	notify.loading("Updating " .. issue.key .. "...")
	issues_api.update_issue(issue.key, input, function(updated, err)
		if not updated then
			notify.error(err)
			done(nil, err)
			return
		end
		notify.success("Updated " .. issue.key, { timeout = 1200 })
		done({ issue_key = issue.key }, nil)
	end)
end

---@param name string
---@param load fun(team_id: string, on_done: fun(items: table[]|nil, err: string|nil)): any
---@param issue LinearIssue
---@param on_items fun(items: table[])
---@param done fun(result: IssuesActionResult|nil, err: string|nil)
local function load_team_items(name, load, issue, on_items, done)
	notify.loading("Loading " .. name .. "...")
	load(assert(issue.team).id, function(items, err)
		if not items then
			err = err or ("Unable to load " .. name)
			notify.error(err)
			done(nil, err)
			return
		end
		notify.clear()
		on_items(items)
	end)
end

---@param context AtlasIssueActionContext
---@param done fun(result: IssuesActionResult|nil, err: string|nil)
local function transition(context, done)
	local issue = assert(context.issue)
	---@cast issue LinearIssue
	load_team_items("workflow states", metadata.list_transitions, issue, function(transitions)
		---@cast transitions IssueTransition[]
		picker.select({
			title = "Transition " .. issue.key,
			items = vim.tbl_filter(function(item)
				return item.to_status_name ~= issue.status
			end, transitions),
			format_item = function(item)
				return item.icon.icon .. " " .. item.name, item.icon.hl_group
			end,
			on_select = function(item)
				if item then
					update(issue, { stateId = item.id }, done)
				else
					done(nil, nil)
				end
			end,
		})
	end, done)
end

---@param context AtlasIssueActionContext
---@param done fun(result: IssuesActionResult|nil, err: string|nil)
local function assign(context, done)
	local issue = assert(context.issue)
	---@cast issue LinearIssue
	local current = issue.assignee and issue.assignee.id
	load_team_items("members", metadata.list_members, issue, function(members)
		---@cast members AtlasUser[]
		-- A failed viewer lookup still leaves the member list usable.
		users.fetch_user(function(me)
			local items = {}
			if me and me.id ~= current then
				table.insert(items, { label = "Assign to me (" .. me.name .. ")", user = me })
			end
			for _, member in ipairs(members) do
				if member.id ~= current and not (me and member.id == me.id) then
					table.insert(items, { label = member.name, user = member })
				end
			end
			if current then
				table.insert(items, { label = "Unassign" })
			end
			picker.select({
				title = "Assign " .. issue.key,
				items = items,
				format_item = function(item)
					if not item.user then
						return item.label, "AtlasTextMuted"
					end
					return icons.get("user") .. " " .. item.label
				end,
				on_select = function(item)
					if item then
						update(issue, { assigneeId = item.user and item.user.id or vim.NIL }, done)
					else
						done(nil, nil)
					end
				end,
			})
		end)
	end, done)
end

---@param labels LinearLabel[]
---@return string[]
local function label_ids(labels)
	local ids = vim.tbl_map(function(label)
		return label.id
	end, labels)
	table.sort(ids)
	return ids
end

---@param context AtlasIssueActionContext
---@param done fun(result: IssuesActionResult|nil, err: string|nil)
local function edit_labels(context, done)
	local issue = assert(context.issue)
	---@cast issue LinearIssue

	---@param details LinearIssueDetails
	local function pick(details)
		load_team_items("labels", metadata.list_labels, issue, function(labels)
			picker.multi_select({
				title = "Labels for " .. issue.key,
				items = labels,
				selected = details.labels,
				key = function(label)
					return label.id
				end,
				format_item = function(label)
					return label.name
				end,
				on_done = function(selected)
					local ids = label_ids(selected)
					if vim.deep_equal(ids, label_ids(details.labels)) then
						done(nil, nil)
						return
					end
					update(issue, { labelIds = ids }, done)
				end,
			})
		end, done)
	end

	if context.details then
		pick(context.details --[[@as LinearIssueDetails]])
		return
	end
	notify.loading("Loading " .. issue.key .. "...")
	issues_api.fetch_issue(issue, nil, function(details, err)
		if not details then
			err = err or "Failed to load issue details"
			notify.error(err)
			done(nil, err)
			return
		end
		pick(details)
	end)
end

---@param context AtlasIssueActionContext
---@param done fun(result: IssuesActionResult|nil, err: string|nil)
local function change_priority(context, done)
	local issue = assert(context.issue)
	---@cast issue LinearIssue
	local editor = require("atlas.issues.providers.linear.ui.editor")
	picker.select({
		title = "Priority for " .. issue.key,
		items = vim.tbl_filter(function(item)
			return item.value ~= (issue.priority_value or 0)
		end, editor.PRIORITIES),
		format_item = function(item)
			return editor.format_priority(item.value)
		end,
		on_select = function(item)
			if item then
				update(issue, { priority = item.value }, done)
			else
				done(nil, nil)
			end
		end,
	})
end

---@param context AtlasIssueActionContext
---@param done fun(result: IssuesActionResult|nil, err: string|nil)
local function toggle_subscription(context, done)
	local issue = assert(context.issue)

	---@param details IssueDetails
	local function toggle(details)
		notify.loading(details.is_subscribed and "Unsubscribing..." or "Subscribing...")
		local subscribe = details.is_subscribed ~= true
		issues_api.set_subscription(issue.key, subscribe, function(subscribed, err)
			if err then
				notify.error(err)
				done(nil, err)
				return
			end
			details.is_subscribed = subscribed
			if subscribed ~= subscribe then
				notify.warn("Linear keeps the assignee subscribed to " .. issue.key)
			else
				notify.success(subscribed and "Subscribed" or "Unsubscribed", { timeout = 1200 })
			end
			if context.details then
				done(nil, nil)
				return
			end
			done({ issue_key = issue.key }, nil)
		end)
	end

	if context.details then
		toggle(context.details)
		return
	end
	issues_api.fetch_issue(issue, nil, function(details, err)
		if not details then
			err = err or "Failed to load issue details"
			notify.error(err)
			done(nil, err)
			return
		end
		toggle(details)
	end)
end

---@param context AtlasIssueActionContext
---@param done fun(result: IssuesActionResult|nil, err: string|nil)
local function search(context, done)
	---@param team LinearTeam|nil
	local function open(team)
		require("atlas.commands.search").open({
			title = team and "Search " .. team.key .. " Issues" or "Search Issues",
			repository = team and team.key,
			issues = context.provider,
		})
	end

	metadata.list_teams(function(teams, err)
		if not teams then
			err = err or "Unable to load teams"
			notify.error(err)
			done(nil, err)
			return
		end
		if #teams <= 1 then
			open(teams[1])
			done(nil, nil)
			return
		end
		local all = { name = "All teams" }
		picker.select({
			title = "Search Issues - Team",
			items = vim.list_extend({ all }, teams),
			format_item = function(team)
				return team == all and team.name or team.key .. " - " .. team.name
			end,
			on_select = function(team)
				if team then
					open(team ~= all and team or nil)
				end
				done(nil, nil)
			end,
		})
	end)
end

---Plain text replaces the search term only; a JSON object replaces the whole query, as the dashboard shows it.
---@param view AtlasLinearIssuesViewConfig
---@param input string
---@return boolean ok
local function apply_search(view, input)
	input = vim.trim(input)
	if input:sub(1, 1) ~= "{" then
		view.search = input ~= "" and input or nil
		return true
	end
	local ok, scope = pcall(vim.json.decode, input)
	if not ok or type(scope) ~= "table" then
		return false
	end
	view.search = json.safe_str(scope.search)
	view.filter = json.nilify(scope.filter)
	view.order_by = json.safe_str(scope.order_by)
	view.include_archived = json.nilify(scope.include_archived)
	return true
end

---@param view AtlasLinearIssuesViewConfig
---@return string
local function search_text(view)
	if view.filter == nil and view.order_by == nil and view.include_archived == nil then
		return view.search or ""
	end
	return vim.json.encode({
		search = view.search,
		filter = view.filter,
		order_by = view.order_by,
		include_archived = view.include_archived,
	})
end

---@param _ AtlasIssueActionContext
---@param done fun(result: IssuesActionResult|nil, err: string|nil)
local function edit_search(_, done)
	local view = issues_state.search_view()
	---@cast view AtlasLinearIssuesViewConfig|nil
	if view then
		vim.ui.input({ prompt = "Linear search (text or JSON): ", default = search_text(view) }, function(input)
			if input == nil then
				return
			end
			if not apply_search(view, input) then
				notify.warn("Invalid Linear search JSON")
				return
			end
			require("atlas.issues.ui.dashboard.controller").refresh_view()
		end)
	end
	done(nil, nil)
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
	id = "transition",
	label = "Change Status",
	icon = icons.get("transition", "actions"),
	is_available = has_team,
	run = transition,
})

register({
	id = "assign",
	label = "Edit Assignee",
	icon = icons.get("user", "actions"),
	is_available = has_team,
	run = assign,
})

register({
	id = "labels",
	label = "Edit Labels",
	icon = icons.get("label", "actions"),
	is_available = has_team,
	run = edit_labels,
})

register({
	id = "priority",
	label = "Change Priority",
	icon = icons.get("edit", "actions"),
	is_available = has_issue,
	run = change_priority,
})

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

register({
	id = "search",
	label = "Search Issues",
	icon = icons.get("search", "actions"),
	run = search,
})

register({
	id = "edit_search",
	label = "Edit Current Search",
	icon = icons.get("search", "actions"),
	run = edit_search,
})

register({
	id = "toggle_subscription",
	label = "Toggle subscription",
	icon = icons.get("notification", "actions"),
	is_available = has_issue,
	run = toggle_subscription,
})

register(actions.manage_templates)
register(actions.browse_issue)
register(actions.copy_issue_key)
register(actions.copy_issue_url)

return ACTIONS
