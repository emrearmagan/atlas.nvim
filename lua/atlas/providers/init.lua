local config = require("atlas.config")
local gitea = require("atlas.providers.forge.gitea")
local forgejo = require("atlas.providers.forge.forgejo")
local request_scope = require("atlas.core.requests")
local url = require("atlas.providers.url")
local azure = require("atlas.providers.azure")
local jira = require("atlas.providers.jira")
local github = require("atlas.providers.github")
local bitbucket = require("atlas.providers.bitbucket")
local gitlab = require("atlas.providers.gitlab")
local linear = require("atlas.providers.linear")

local M = {}

---@alias AtlasPullsProviderId "azure"|"bitbucket"|"github"|"gitlab"|"gitea"|"forgejo"
---@alias AtlasIssuesProviderId "azure"|"jira"|"github"|"gitlab"|"gitea"|"forgejo"|"linear"
---@alias AtlasProviderId AtlasPullsProviderId|AtlasIssuesProviderId
---@alias AtlasDomain "pulls"|"issues"
---@alias AtlasEntity "pr"|"issue"|"repo"|"pipeline"|"commit"

---@class AtlasTarget
---@field provider AtlasProviderId
---@field domain AtlasDomain
---@field entity AtlasEntity
---@field url string
---@field host string
---@field repo_full_name string|nil owner/repo, group/subgroup/repo (GitLab), workspace/repo (Bitbucket) or project/repo (Azure DevOps)
---@field id string|number|nil Number of the pull request, issue or pipeline, the Jira issue key, the commit SHA, or the item on a page: discussion number or release tag
---@field repository_url string|nil Clone URL
---@field page string|nil Repository browser page the URL points to, or "builds" for a pull request's pipelines

---@class AtlasProviderDomain
---@field module string
---@field icon AtlasIconStyle|nil
---@field bookmark_key string|nil
---@field bookmark_label string|nil

---@class AtlasProvider
---@field id AtlasProviderId
---@field name string
---@field hostname fun(): string|nil
---@field resolver { resolve: fun(value: string, parsed: AtlasParsedUrl|nil): AtlasTarget|nil, string|nil, reference: (fun(value: string, repository: AtlasTarget, domain: AtlasDomain|nil): AtlasTarget|nil, string|nil)|nil, owns_key: (fun(value: string): boolean)|nil }
---@field domains table<"pulls"|"issues", AtlasProviderDomain>
---@field capabilities AtlasProviderCapabilities|nil

---@type AtlasProvider[]
local all = {}

---@param provider AtlasProvider
local function add(provider)
	M[provider.id] = provider
	table.insert(all, provider)
end

---@param domain "pulls"|"issues"|nil
---@return AtlasProvider[]
function M.list(domain)
	local result = {}
	for _, provider in ipairs(all) do
		if domain == nil or provider.domains[domain] ~= nil then
			table.insert(result, provider)
		end
	end
	return result
end

---@param id AtlasProviderId
---@param domain "pulls"|"issues"
---@return AtlasProviderDomain|nil
function M.domain(id, domain)
	local provider = M[id]
	return provider and provider.domains[domain] or nil
end

---@param id AtlasProviderId
---@param domain "pulls"|"issues"
---@return PullsProvider|IssuesProvider|nil
function M.load(id, domain)
	local provider = M[id]
	local provider_domain = provider and provider.domains[domain] or nil
	if provider_domain == nil then
		return nil
	end
	local implementation = require(provider_domain.module)
	implementation.shared = provider.capabilities or {}
	implementation.id = id
	implementation.name = provider.name
	if provider_domain.icon ~= nil then
		implementation.icon = provider_domain.icon.icon
		implementation.hl_group = provider_domain.icon.hl_group
	end
	return implementation
end

---@param value string
---@return string
local function clean(value)
	local cleaned = vim.trim(tostring(value or ""))
	return cleaned:match("^<(.*)>$") or cleaned
end

---Resolves a provider URL, Git remote or Jira key.
---@param value string
---@return AtlasTarget|nil, string|nil
function M.resolve(value)
	local cleaned = clean(value)
	local parsed, parse_err = url.parse(cleaned)
	-- A resolver that owns a bare key (Linear, for a cached team key) takes it before the registry order applies.
	for _, provider in ipairs(all) do
		if provider.resolver.owns_key and provider.resolver.owns_key(cleaned) then
			return provider.resolver.resolve(cleaned, parsed)
		end
	end
	local resolve_err
	for _, provider in ipairs(all) do
		local target, err = provider.resolver.resolve(cleaned, parsed)
		if target then
			return target
		end
		resolve_err = resolve_err or err
	end

	return nil, resolve_err or (parsed and "Unsupported Atlas URL") or parse_err or "Unsupported Atlas target"
end

---Resolves a reference like #12, !12, owner/repo#12 or a commit hash against a repository.
---@param value string
---@param repository AtlasTarget
---@param domain AtlasDomain|nil
---@return AtlasTarget|nil, string|nil
function M.reference(value, repository, domain)
	local cleaned = clean(value)
	local reference = M[repository.provider].resolver.reference
	if not reference then
		return nil, M[repository.provider].name .. " has no references"
	end

	local target, err = reference(cleaned, repository, domain)
	if not target and not err then
		err = "Unsupported reference: " .. cleaned
	end
	return target, err
end

---Resolves a URL or Jira key, or else a reference against `opts.repository` or the local Git repository.
---@param value string
---@param opts { repository?: AtlasTarget, domain?: AtlasDomain }|nil
---@param on_done fun(target: AtlasTarget|nil, err: string|nil, repository: AtlasTarget|nil) `repository` is set when the value was taken as a reference.
---@return { cancel: fun() }|nil
function M.find(value, opts, on_done)
	opts = opts or {}
	local cleaned = clean(value)
	local target, err = M.resolve(cleaned)
	-- URLs and Git remotes always have a colon, references never do.
	if target or cleaned:find(":", 1, true) then
		on_done(target, err)
		return nil
	end

	local function resolve_reference(repository)
		if not repository then
			on_done(nil, "No supported Git repository found for " .. cleaned)
			return
		end
		local reference, reference_err = M.reference(value, repository, opts.domain)
		on_done(reference, reference_err, repository)
	end

	if opts.repository then
		resolve_reference(opts.repository)
		return nil
	end
	return require("atlas.core.git").local_repository(nil, resolve_reference)
end

-- A number can be a pull request or an issue, so a reference is tried as a pull request first.
---@param value string A pull request or issue URL, a Jira key, or a reference like "#12" or "owner/repo#12".
---@param repository AtlasTarget|nil References are resolved against this repository.
---@param on_done fun(target: AtlasTarget|nil, item: PullRequest|Issue|nil, err: string|nil)
---@return { cancel: fun() }
function M.find_item(value, repository, on_done)
	local scope = request_scope.new()
	local resolved = M.resolve(value)
	local domains = resolved and { resolved.domain } or { "pulls", "issues" }

	local function try(err)
		local domain = table.remove(domains, 1)
		if not domain then
			on_done(nil, nil, err or (value .. " not found"))
			return
		end

		local target = resolved or repository and M.reference(value, repository, domain)
		local provider = target and M.load(target.provider, domain)
		if not target or not provider then
			try(err)
			return
		end

		local ref = domain == "pulls" and { id = target.id, repo_full_name = target.repo_full_name }
			or provider.issue_ref(target)
		if not ref then
			try(err)
			return
		end

		scope.run(function(done)
			return provider.capabilities.core.fetch_by_refs({ ref }, { force_refresh = false }, done)
		end, function(items, fetch_err)
			if items and items[1] then
				on_done(target, items[1])
			else
				try(fetch_err)
			end
		end)
	end

	try()
	return { cancel = scope.cancel }
end

---@param domain "pulls"|"issues"
---@return AtlasProvider[]
function M.configured(domain)
	local result = {}
	for _, provider in ipairs(M.list(domain)) do
		if config.provider_options(provider.id) ~= nil then
			table.insert(result, provider)
		end
	end
	return result
end

add(jira)
add(github)
add(bitbucket)
add(gitlab)
add(azure)
add(linear)

add(gitea)
add(forgejo)

return M
