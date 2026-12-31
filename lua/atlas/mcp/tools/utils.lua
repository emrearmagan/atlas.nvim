local git = require("atlas.core.git")
local options = require("atlas.config")
local providers = require("atlas.providers")
local request_scope = require("atlas.core.requests")

local M = {}

local ENTITIES = { pulls = "pr", issues = "issue" }

M.QUERY = {
	type = "string",
	description = "Search text in the provider's own syntax, like GitHub qualifiers or Jira JQL. Leave it out to list the open ones in repository.",
}

---@param user AtlasUser|nil
---@return string|nil
function M.user(user)
	return user and (user.username or user.name) or nil
end

---@param domain "pulls"|"issues"
---@return table
function M.provider(domain)
	return {
		type = "string",
		enum = vim.tbl_map(function(provider)
			return provider.id
		end, providers.list(domain)),
		description = "Only search this provider. Defaults to every configured one.",
	}
end

---@param provider_id AtlasProviderId|nil
---@param context AtlasMcpContext
---@return string
local function missing(provider_id, context)
	if context.editor_error then
		return context.editor_error
	end
	local provider = provider_id and providers[provider_id]
	if not provider then
		return "No provider is configured in your Atlas setup"
	end
	return provider.name .. " is not configured in your Atlas setup"
end

---@param value string|nil
---@param cwd string
---@param on_done fun(repository: { name: string, provider: AtlasProviderId|nil }|nil, err: string|nil)
local function repository(value, cwd, on_done)
	if not value then
		on_done(nil)
		return
	end
	if value == "." then
		git.local_repository(cwd, function(target, err)
			if not target then
				on_done(nil, err or "No supported Git repository in the current directory")
				return
			end
			on_done({ name = target.repo_full_name, provider = target.provider })
		end)
		return
	end
	-- URLs and Git remotes have a colon, owner/repo and Jira keys don't.
	if value:find(":", 1, true) then
		local target, err = providers.resolve(value)
		if not target or not target.repo_full_name then
			on_done(nil, err or ("Not a repository: " .. value))
			return
		end
		on_done({ name = target.repo_full_name, provider = target.provider })
		return
	end
	on_done({ name = value })
end

---@param domain "pulls"|"issues"
---@param args { query?: string, repository?: string, provider?: AtlasProviderId }
---@param context AtlasMcpContext
---@param fetch fun(provider: PullsProvider|IssuesProvider, search: { repository?: string, query: string }, done: fun(items: table[], err: string|nil)): ({ cancel: fun() }|nil)
---@param on_done fun(result: { items: table[], errors: table<string, string>|nil }|nil, err: string|nil)
function M.search(domain, args, context, fetch, on_done)
	local query = vim.trim(args.query or "")
	repository(args.repository, context.cwd, function(repo, err)
		if err then
			on_done(nil, err)
			return
		end
		if query == "" and not repo then
			on_done(nil, "Pass a query or a repository")
			return
		end

		local provider_id = args.provider or (repo and repo.provider)
		local search = { repository = repo and repo.name, query = query }
		local starts = {}
		for _, entry in ipairs(providers.configured(domain)) do
			if not provider_id or entry.id == provider_id then
				local provider = assert(providers.load(entry.id, domain))
				starts[entry.id] = function(done)
					return fetch(provider, search, done)
				end
			end
		end
		if vim.tbl_isempty(starts) then
			on_done(nil, missing(provider_id, context))
			return
		end

		request_scope.new().all(starts, function(values, errors)
			local ids = vim.tbl_keys(starts)
			table.sort(ids)
			local items = {}
			for _, id in ipairs(ids) do
				vim.list_extend(items, values[id] or {})
			end
			if #items == 0 and not vim.tbl_isempty(errors) then
				on_done(nil, table.concat(vim.tbl_values(errors), "; "))
				return
			end
			on_done({ items = items, errors = not vim.tbl_isempty(errors) and errors or nil })
		end)
	end)
end

---@param ref any A URL, a Jira key, or a reference like #12 in the repository in the current directory.
---@param domain "pulls"|"issues"
---@param context AtlasMcpContext
---@param on_done fun(target: AtlasTarget|nil, provider: PullsProvider|IssuesProvider|nil, err: string|nil)
function M.target(ref, domain, context, on_done)
	ref = vim.trim(tostring(ref or ""))

	---@param target AtlasTarget|nil
	---@param err string|nil
	local function check(target, err)
		if not target or target.entity ~= ENTITIES[domain] then
			on_done(nil, nil, err or ("Not a " .. (domain == "pulls" and "pull request" or "issue") .. ": " .. ref))
			return
		end
		if not options.provider_options(target.provider) then
			on_done(nil, nil, missing(target.provider, context))
			return
		end
		on_done(target, providers.load(target.provider, domain))
	end

	local target, err = providers.resolve(ref)
	if target or ref:find(":", 1, true) then
		check(target, err)
		return
	end
	git.local_repository(context.cwd, function(repo)
		if not repo then
			on_done(nil, nil, "No supported Git repository in the current directory for " .. ref)
			return
		end
		check(providers.reference(ref, repo, domain))
	end)
end

return M
