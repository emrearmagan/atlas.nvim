---@alias AtlasAzureActionId
---| AtlasPullActionId
---| "reopen"
---| "labels"
---| "open_repo"

local actions = require("atlas.pulls.actions")
local action_utils = require("atlas.pulls.actions.utils")
local azure_search = require("atlas.providers.azure.completion.search")
local icons = require("atlas.ui.shared.icons")
local notify = require("atlas.core.notify")
local picker = require("atlas.ui.picker")
local pullrequests_api = require("atlas.pulls.providers.azure.api.pullrequests")
local query = require("atlas.providers.azure.query")
local repositories = require("atlas.providers.azure.repositories")
local state = require("atlas.pulls.state")

---@type AtlasPullAction[]
local ACTIONS = {}

---@param action AtlasPullAction
local function register(action)
	table.insert(ACTIONS, action)
end

---@param title string
---@param on_select fun(repo: { name: string, project: { name: string } })
---@param done fun(result: PullsActionResult|nil, err: string|nil)
local function select_repository(title, on_select, done)
	notify.loading("Loading repositories...")
	repositories.fetch_repositories(function(items, err)
		if err then
			notify.error(err)
			done(nil, err)
			return
		end
		---@cast items table[]
		notify.clear()
		picker.select({
			title = title,
			items = items,
			format_item = function(repo)
				return repo.project.name .. "/" .. repo.name
			end,
			on_select = function(repo)
				if repo then
					on_select(repo)
				else
					done(nil, nil)
				end
			end,
		})
	end)
end

---@param context AtlasPullActionContext
---@param done fun(result: PullsActionResult|nil, err: string|nil)
local function search(context, done)
	select_repository("Search Pull Requests - Repository", function(repo)
		local full_name = repo.project.name .. "/" .. repo.name
		require("atlas.commands.search").open({
			title = "Search " .. full_name .. " Pull Requests",
			repository = full_name,
			pulls = context.provider,
		})
		done(nil, nil)
	end, done)
end

---@param context AtlasPullActionContext
---@param done fun(result: PullsActionResult|nil, err: string|nil)
local function open_view(context, done)
	local current = state.provider == context.provider and state.query ~= "" and state.query or nil
	local initial = current
		or query.query({
			name = "Search",
			project = context.pr and context.pr.repo.owner,
			repository = context.pr and context.pr.repo.repo_name,
			scope = "all",
		})
	azure_search.edit("pulls", initial, function(input)
		local filters, err = query.parse(input)
		if not filters then
			notify.warn(err)
			return
		end
		require("atlas").open("pulls", "azure", { initial_view = filters })
	end)
	done(nil, nil)
end

---@param _ AtlasPullActionContext
---@param done fun(result: PullsActionResult|nil, err: string|nil)
local function edit_search(_, done)
	local view = state.search_view()
	if not view then
		done(nil, nil)
		return
	end
	---@cast view AtlasAzurePullsViewConfig
	azure_search.edit("pulls", state.query, function(input)
		local ok, err = query.apply(view, input)
		if not ok then
			notify.warn(err)
			return
		end
		require("atlas.pulls.ui.dashboard.controller").refresh_view()
	end)
	done(nil, nil)
end

---@param context AtlasPullActionContext
---@param done fun(result: PullsActionResult|nil, err: string|nil)
local function browse_repositories(context, done)
	select_repository("Browse Repository", function(repo)
		local full_name = repo.project.name .. "/" .. repo.name
		require("atlas.ui.repository").open(full_name, context.provider, { page = context.page })
		done(nil, nil)
	end, done)
end

---@param context AtlasPullActionContext
---@param done fun(result: PullsActionResult|nil, err: string|nil)
local function open_repo(context, done)
	select_repository("Open Repository", function(repo)
		local view = context.provider.search_view({ repository = repo.project.name .. "/" .. repo.name })
		require("atlas").open("pulls", "azure", { initial_view = view })
		done(nil, nil)
	end, done)
end

register(actions.approve)
register(actions.request_changes)
register({
	id = "merge",
	label = "Merge PR",
	icon = icons.get("merge", "actions"),
	is_available = actions.merge.is_available,
	run = actions.merge.run,
})
register(actions.decline)
register({
	id = "reopen",
	label = "Reopen PR",
	icon = icons.get("reopen", "actions"),
	is_available = function(ctx)
		return ctx.pr ~= nil and ctx.pr.state == "declined"
	end,
	run = function(ctx, done)
		notify.loading("Reopening PR...")
		pullrequests_api.reopen(assert(ctx.pr), function(ok, err)
			if not ok then
				notify.error(err or "Reopen failed")
				done(nil, err or "Reopen failed")
				return
			end
			notify.success("PR reopened", { timeout = 1200 })
			done({ changed_pr = true }, nil)
		end)
	end,
})
register(actions.edit_pr)
register({
	id = "labels",
	label = "Edit Tags",
	icon = icons.get("label", "actions"),
	is_available = action_utils.has_pr,
	run = function(ctx, done)
		local pr = assert(ctx.pr)
		notify.loading("Loading tags...")
		pullrequests_api.fetch_labels(pr, function(labels, err)
			if err then
				notify.error(err)
				done(nil, err)
				return
			end
			---@cast labels { name: string }[]
			local names = vim.tbl_map(function(label)
				return label.name
			end, labels)
			notify.success("Tags loaded", { timeout = 1200 })
			vim.ui.input({ prompt = "Tags (separated by ;): ", default = table.concat(names, "; ") }, function(input)
				if input == nil then
					done({ changed_pr = false }, nil)
					return
				end
				local selected = {}
				for name in input:gmatch("[^;]+") do
					local tag = vim.trim(name)
					if tag ~= "" then
						table.insert(selected, tag)
					end
				end
				notify.loading("Updating tags...")
				pullrequests_api.update_labels(pr, selected, labels, function(ok, update_err)
					if not ok then
						notify.error(update_err or "Update tags failed")
						done(nil, update_err or "Update tags failed")
						return
					end
					notify.success("Tags updated", { timeout = 1200 })
					done({ changed_pr = true }, nil)
				end)
			end)
		end)
	end,
})
register(actions.ready_for_review)
register(actions.convert_to_draft)
register(actions.edit_reviewers)

register({ id = "search", label = "Search Pull Requests", icon = icons.get("search", "actions"), run = search })
register({ id = "open_repo", label = "Open Repository", icon = icons.get("search", "actions"), run = open_repo })
register(actions.browse_repository)
register({
	id = "browse_repositories",
	label = "Browse Repository",
	icon = icons.get("overview"),
	run = browse_repositories,
})
register({
	id = "search_pull_requests",
	label = "Open Search View",
	icon = icons.get("search", "actions"),
	run = open_view,
})
register({
	id = "edit_search",
	label = "Edit Current Search",
	icon = icons.get("search", "actions"),
	is_available = function(context)
		return state.provider == context.provider and state.search_view() ~= nil
	end,
	run = edit_search,
})

register(actions.open_pipelines)
register(actions.open_diff)
register(actions.checkout)

register(actions.copy_id)
register(actions.copy_url)
register(actions.open_in_browser)

return ACTIONS
