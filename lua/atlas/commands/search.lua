local M = {}

local config = require("atlas.config")
local git = require("atlas.core.git")
local notify = require("atlas.core.notify")
local picker = require("atlas.ui.picker")
local picker_format = require("atlas.ui.picker.format")
local providers = require("atlas.providers")
local request_scope = require("atlas.core.requests")

local domain_labels = {
	pulls = "Pull Requests",
	issues = "Issues",
}

---@class AtlasSearchEntry
---@field id AtlasProviderId
---@field label string
---@field open fun()

---@param provider PullsProvider
---@return fun()|nil
local function pulls_search(provider)
	local actions = require("atlas.pulls.actions")
	local context = { provider = provider }
	if not actions.is_available("search", context) then
		return nil
	end
	return function()
		actions.run("search", context)
	end
end

---@param provider IssuesProvider
---@return fun()|nil
local function issues_search(provider)
	local actions = require("atlas.issues.actions")
	local context = { provider = provider }
	if not actions.is_available("search", context) then
		return nil
	end
	return function()
		actions.run("search", context)
	end
end

---@return AtlasSearchEntry[]
local function configured_searches()
	local entries = {}
	for _, provider_config in ipairs(providers.list()) do
		for _, domain in ipairs({ "pulls", "issues" }) do
			if provider_config.domains[domain] and config.provider_options(provider_config.id) then
				local provider = assert(providers.load(provider_config.id, domain))
				local search
				if domain == "pulls" then
					---@cast provider PullsProvider
					search = pulls_search(provider)
				else
					---@cast provider IssuesProvider
					search = issues_search(provider)
				end
				if search then
					table.insert(entries, {
						id = provider_config.id,
						label = provider_config.name .. " " .. domain_labels[domain],
						open = search,
					})
				end
			end
		end
	end
	return entries
end

---@param entries AtlasSearchEntry[]
---@param prompt string
local function choose(entries, prompt)
	if #entries == 1 then
		entries[1].open()
		return
	end

	picker.select({
		title = prompt,
		items = entries,
		format_item = function(entry)
			return entry.label
		end,
		on_select = function(entry)
			if entry then
				entry.open()
			end
		end,
	})
end

---@param opts { repository?: string, pulls?: PullsProvider, issues?: IssuesProvider }
---@param query string
---@param on_done fun(items: { key: string, provider: PullsProvider|IssuesProvider, pr?: PullRequest, issue?: Issue }[], err: string|nil)
---@return { cancel: fun() }|nil
local function fetch_items(opts, query, on_done)
	query = vim.trim(query)
	if query == "" and not opts.repository then
		on_done({}, nil)
		return nil
	end

	local search = { repository = opts.repository, query = query }
	local fetch_opts = { force_refresh = false, pagelen = 20 }
	local pulls, issues = opts.pulls, opts.issues
	local starts = {}
	if pulls then
		starts.pulls = function(done)
			local view = pulls.search_view(search)
			return pulls.capabilities.core.fetch_pullrequests(view, fetch_opts, function(page, errors)
				done(page.items, errors and table.concat(errors, "; "))
			end)
		end
	end
	if issues then
		starts.issues = function(done)
			local view = issues.search_view(search)
			return issues.capabilities.core.fetch_issues(view, fetch_opts, function(page, err)
				done(page.items, err)
			end)
		end
	end

	local scope = request_scope.new()
	scope.all(starts, function(values, errors)
		local items = {}
		for _, pr in ipairs(values.pulls or {}) do
			table.insert(items, { key = "pr:" .. pr.repo_full_name .. "#" .. pr.id, provider = pulls, pr = pr })
		end
		for _, issue in ipairs(values.issues or {}) do
			table.insert(items, { key = "issue:" .. issue.key, provider = issues, issue = issue })
		end
		local err = table.concat(vim.tbl_values(errors), "; ")
		on_done(items, err ~= "" and err or nil)
	end)
	return { cancel = scope.cancel }
end

---@param opts { title: string, repository?: string, pulls?: PullsProvider, issues?: IssuesProvider } `repository` can be a Jira project key; nil searches everywhere the providers can.
function M.open(opts)
	picker.search({
		title = opts.title,
		fetch_on_open = opts.repository ~= nil,
		key = function(item)
			return item.key
		end,
		format_item = function(item)
			if item.pr then
				return picker_format.pullrequest_item(item.pr, opts.repository == nil)
			end
			return picker_format.issue_item(item.issue)
		end,
		preview_item = function(item, done, width)
			local provider = item.provider
			local pr, issue = item.pr, item.issue
			if pr then
				---@cast provider PullsProvider
				return provider.capabilities.core.fetch_pullrequest(pr, { force_refresh = false }, function(details)
					done(picker_format.pullrequest(pr, details, width))
				end)
			end

			---@cast provider IssuesProvider
			---@cast issue Issue
			return provider.capabilities.core.fetch_issue(issue, nil, function(details)
				done(picker_format.issue(issue, details, width, { provider = provider.id }))
			end)
		end,
		fetch = function(query, done)
			return fetch_items(opts, query, done)
		end,
		on_select = function(item)
			if item.pr then
				require("atlas.pulls.ui.detail").open(item.pr, { provider = item.provider })
			else
				require("atlas.issues.ui.detail").open(item.issue, { provider = item.provider })
			end
		end,
	})
end

---@param repository AtlasTarget
local function search_repository(repository)
	local id = repository.provider
	if not config.provider_options(id) then
		notify.error(providers[id].name .. " is not configured", { vim_notify = true })
		return
	end

	local pulls = providers.load(id, "pulls")
	local issues = providers.load(id, "issues")
	---@cast pulls PullsProvider|nil
	---@cast issues IssuesProvider|nil
	M.open({
		title = "Search " .. repository.repo_full_name,
		repository = repository.repo_full_name,
		pulls = pulls,
		issues = issues,
	})
end

---@param target string|nil A provider ID, "." for the current repository, or nil to ask.
function M.run(target)
	if target == "." then
		git.local_repository(nil, function(repository)
			if repository then
				search_repository(repository)
				return
			end
			notify.warn("No supported Git repository found", { vim_notify = true })
			M.run(nil)
		end)
		return
	end

	local entries = configured_searches()
	if target then
		local matches = vim.tbl_filter(function(entry)
			return entry.id == target
		end, entries)
		if #matches > 0 then
			choose(matches, "Search " .. providers[target].name .. " in:")
			return
		end
		local name = vim.tbl_get(providers, target, "name") or target
		notify.warn("Search is not available for " .. name, { vim_notify = true })
	end

	if #entries == 0 then
		notify.error("No searchable providers configured", { vim_notify = true })
		return
	end
	choose(entries, "Search in:")
end

---@param arglead string
---@return string[]
function M.complete(arglead)
	local result, seen = {}, {}
	for _, entry in ipairs(configured_searches()) do
		if not seen[entry.id] and entry.id:find(arglead, 1, true) == 1 then
			seen[entry.id] = true
			table.insert(result, entry.id)
		end
	end
	return result
end

return M
