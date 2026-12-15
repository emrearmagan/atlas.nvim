local actions = require("atlas.issues.actions")
local azure_search = require("atlas.providers.azure.completion.search")
local icons = require("atlas.ui.shared.icons")
local issues_api = require("atlas.issues.providers.azure.api.issues")
local notify = require("atlas.core.notify")
local picker = require("atlas.ui.picker")
local projects_api = require("atlas.issues.providers.azure.api.projects")
local users = require("atlas.providers.azure.users")

---@type AtlasIssueAction[]
local ACTIONS = {}

---@param action AtlasIssueAction
local function register(action)
	table.insert(ACTIONS, action)
end

---@param context AtlasIssueActionContext
---@return boolean, string|nil
local function has_issue(context)
	return context.issue ~= nil, "No work item selected"
end

---@param issue Issue
---@param fields table<string, any>
---@param done fun(result: IssuesActionResult|nil, err: string|nil)
local function update(issue, fields, done)
	notify.loading("Updating work item...")
	issues_api.update(issue, fields, function(ok, err)
		if not ok then
			notify.error(err)
			done(nil, err)
			return
		end
		notify.success("Work item updated", { timeout = 1200 })
		done({ issue_key = issue.key }, nil)
	end)
end

---@param title string
---@param on_select fun(project: string)
---@param done fun(result: IssuesActionResult|nil, err: string|nil)
local function select_project(title, on_select, done)
	notify.loading("Loading projects...")
	projects_api.fetch_projects(function(projects, err)
		if err then
			notify.error(err)
			done(nil, err)
			return
		end
		notify.clear()
		---@cast projects table[]
		picker.select({
			title = title,
			items = projects,
			format_item = function(project)
				return project.name
			end,
			on_select = function(project)
				if project then
					on_select(project.name)
				else
					done(nil, nil)
				end
			end,
		})
	end)
end

---@param context AtlasIssueActionContext
---@param on_select fun(project: string)
---@param done fun(result: IssuesActionResult|nil, err: string|nil)
local function with_project(context, on_select, done)
	local state = require("atlas.issues.state")
	local view = state.provider == context.provider and state.search_view() or nil
	---@cast view AtlasAzureIssuesViewConfig|nil
	local issue = context.issue
	---@cast issue AzureIssue|nil
	local project = context.project_path or (issue and issue.project) or (view and view.project)
	if project then
		on_select(project)
		return
	end
	select_project("Project", on_select, done)
end

register({
	id = "transition",
	label = "Change State",
	icon = icons.get("transition", "actions"),
	is_available = has_issue,
	run = function(context, done)
		local issue = assert(context.issue)
		notify.loading("Loading work item states...")
		issues_api.list_states(issue, function(states, err)
			if err then
				notify.error(err)
				done(nil, err)
				return
			end
			notify.clear()
			---@cast states table[]
			local available = vim.tbl_filter(function(state)
				return state.name ~= issue.status
			end, states)
			picker.select({
				title = "Work item state",
				items = available,
				format_item = function(state)
					return state.name
				end,
				on_select = function(state)
					if state then
						update(issue, { ["System.State"] = state.name }, done)
					else
						done(nil, nil)
					end
				end,
			})
		end)
	end,
})

register({
	id = "edit_issue",
	label = "Edit Work Item",
	icon = icons.get("edit", "actions"),
	is_available = has_issue,
	run = function(context, done)
		local issue = assert(context.issue)
		---@cast issue AzureIssue
		return require("atlas.issues.providers.azure.ui.editor").edit(issue, function(updated, err)
			if updated then
				notify.success("Work item updated", { timeout = 1200 })
			end
			done(updated and { issue_key = updated.key } or nil, err)
		end)
	end,
})

register({
	id = "assign",
	label = "Assign Work Item",
	icon = icons.get("user", "actions"),
	is_available = has_issue,
	run = function(context, done)
		local issue = assert(context.issue)
		---@cast issue AzureIssue
		notify.loading("Loading members...")
		users.fetch_project_members(issue.project, function(members, err)
			if err then
				notify.error(err)
				done(nil, err)
				return
			end
			notify.clear()
			local items = { { name = "Unassigned", username = "" } }
			local seen = {}
			for _, member in ipairs(members or {}) do
				local user = users.to_user(member)
				if user and user.username and not seen[user.username] then
					seen[user.username] = true
					table.insert(items, user)
				end
			end
			picker.select({
				title = "Assign work item #" .. issue.key,
				items = items,
				format_item = function(user)
					if user.username == "" then
						return user.name
					end
					return string.format("%s %s (%s)", icons.get("user"), user.name, user.username)
				end,
				on_select = function(user)
					if user then
						update(issue, { ["System.AssignedTo"] = user.username }, done)
					else
						done(nil, nil)
					end
				end,
			})
		end)
	end,
})

register({
	id = "labels",
	label = "Edit Tags",
	icon = icons.get("label", "actions"),
	is_available = has_issue,
	run = function(context, done)
		local issue = assert(context.issue)
		issues_api.fetch_issue(issue, {}, function(details, err)
			if err then
				notify.error(err)
				done(nil, err)
				return
			end
			---@cast details AzureIssueDetails
			local names = vim.tbl_map(function(label)
				return label.name
			end, details.labels)
			vim.ui.input({ prompt = "Tags (separated by ;): ", default = table.concat(names, "; ") }, function(input)
				if input == nil then
					done(nil, nil)
					return
				end
				update(issue, { ["System.Tags"] = input }, done)
			end)
		end)
	end,
})

register({
	id = "create_issue",
	label = "Create Work Item",
	icon = icons.get("create", "actions"),
	run = function(context, done)
		with_project(context, function(project)
			require("atlas.issues.providers.azure.ui.editor").open(project, function(issue, err)
				if issue then
					notify.success("Work item created", { timeout = 1200 })
				end
				done(issue and { issue_key = issue.key } or nil, err)
			end)
		end, done)
	end,
})

register({
	id = "delete_issue",
	label = "Delete Work Item",
	icon = icons.get("delete", "actions"),
	confirm = function(context)
		return string.format("Move work item #%s to the recycle bin?", assert(context.issue).key)
	end,
	is_available = has_issue,
	run = function(context, done)
		local issue = assert(context.issue)
		issues_api.delete(issue, function(ok, err)
			if not ok then
				notify.error(err)
				done(nil, err)
				return
			end
			notify.success("Work item moved to recycle bin", { timeout = 1200 })
			done({ issue_key = issue.key, removed = true }, nil)
		end)
	end,
})

register({
	id = "search",
	label = "Search Work Items",
	icon = icons.get("search", "actions"),
	run = function(context, done)
		select_project("Search Work Items - Project", function(project)
			require("atlas.commands.search").open({
				title = "Search " .. project .. " Work Items",
				repository = project,
				issues = context.provider,
			})
			done(nil, nil)
		end, done)
	end,
})

register({
	id = "open_project",
	label = "Open Project",
	icon = icons.get("search", "actions"),
	run = function(context, done)
		select_project("Open Project", function(project)
			local view = context.provider.search_view({ repository = project })
			require("atlas").open("issues", "azure", { initial_view = view })
			done(nil, nil)
		end, done)
	end,
})

register({
	id = "search_wiql",
	label = "Search WIQL",
	icon = icons.get("search", "actions"),
	run = function(context, done)
		with_project(context, function(project)
			local default = "SELECT [System.Id] FROM WorkItems WHERE [System.TeamProject] = @project"
			azure_search.edit("wiql", default, function(input)
				require("atlas").open("issues", "azure", {
					initial_view = { name = "Search", layout = "plain", project = project, search = input },
				})
			end)
			done(nil, nil)
		end, done)
	end,
})

register({
	id = "edit_search",
	label = "Edit WIQL",
	icon = icons.get("search", "actions"),
	run = function(_, done)
		local state = require("atlas.issues.state")
		azure_search.edit("wiql", state.query, function(input)
			local view = state.search_view()
			if view then
				view.search = input
				require("atlas.issues.ui.dashboard.controller").refresh_view()
			end
		end)
		done(nil, nil)
	end,
})

register(actions.manage_templates)
register(actions.browse_issue)
register(actions.copy_issue_key)
register(actions.copy_issue_url)

return ACTIONS
