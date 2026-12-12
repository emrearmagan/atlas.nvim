local config = require("atlas.config")
local url = require("atlas.providers.url")
local azure = require("atlas.providers.azure")
local jira = require("atlas.providers.jira")
local github = require("atlas.providers.github")
local bitbucket = require("atlas.providers.bitbucket")
local gitlab = require("atlas.providers.gitlab")

local M = {}

---@alias AtlasPullsProviderId "azure"|"bitbucket"|"github"|"gitlab"
---@alias AtlasIssuesProviderId "azure"|"jira"|"github"|"gitlab"
---@alias AtlasProviderId AtlasPullsProviderId|AtlasIssuesProviderId
---@alias AtlasDomain "pulls"|"issues"
---@alias AtlasEntity "pr"|"issue"|"repo"|"pipeline"

---@class AtlasTarget
---@field provider AtlasProviderId
---@field domain AtlasDomain
---@field entity AtlasEntity
---@field url string
---@field host string
---@field repo_full_name string|nil owner/repo, group/subgroup/repo (GitLab), workspace/repo (Bitbucket) or project/repo (Azure DevOps)
---@field id string|number|nil Number of the pull request, issue or pipeline, the Jira issue key, or the item on a page: discussion number or release tag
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
---@field resolver { resolve: fun(value: string, parsed: AtlasParsedUrl|nil): AtlasTarget|nil, string|nil }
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

---@param id AtlasProviderId
---@param image_url string
---@param ref string|nil
---@param on_done fun(content?: string, err?: string)
---@return { cancel: fun() }
function M.download_image(id, image_url, ref, on_done)
	if id == "github" then
		return require("atlas.providers.github.client").download_image(image_url, on_done)
	elseif id == "gitlab" then
		return require("atlas.providers.gitlab.client").download_image(image_url, ref, on_done)
	elseif id == "jira" then
		return require("atlas.providers.jira.client").download_image(image_url, ref, on_done)
	elseif id == "bitbucket" then
		return require("atlas.providers.bitbucket.client").download_image(image_url, on_done)
	elseif id == "azure" then
		return require("atlas.providers.azure.client").download_image(image_url, on_done)
	end
	return require("atlas.core.http").download(image_url, {}, on_done)
end

---True for "#12", "!12" or "12": a number that can only be resolved against a repository.
---@param value string
---@return boolean
function M.is_reference(value)
	return vim.trim(value):match("^[#!]?%d+$") ~= nil
end

---@param value string
---@param opts? { repository?: AtlasTarget, domain?: AtlasDomain }
---@return AtlasTarget|nil, string|nil
function M.resolve(value, opts)
	opts = opts or {}
	local cleaned = tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
	cleaned = cleaned:match("^<(.*)>$") or cleaned

	local prefix, number = cleaned:match("^([#!]?)(%d+)$")
	if number then
		local repository = opts.repository
		if not repository then
			return nil, "A numeric reference requires a supported local Git repository"
		end
		local domain = opts.domain or repository.domain
		if prefix == "!" and (repository.provider ~= "gitlab" or domain ~= "pulls") then
			return nil, "! references are only supported for GitLab merge requests"
		end
		if not M.domain(repository.provider, domain) then
			return nil, string.format("Provider does not support %s: %s", domain, repository.provider)
		end
		local id = assert(tonumber(number))
		---@cast id integer
		return vim.tbl_extend("force", {}, repository, {
			domain = domain,
			entity = domain == "pulls" and "pr" or "issue",
			id = id,
		})
	end

	local parsed, parse_err = url.parse(cleaned)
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

return M
