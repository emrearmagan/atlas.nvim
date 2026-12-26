local url = require("atlas.providers.url")
local utils = require("atlas.core.utils")

local M = {}

---@param service ForgeService
---@return { resolve: fun(value: string, parsed: AtlasParsedUrl|nil): AtlasTarget|nil, string|nil, reference: fun(value: string, repository: AtlasTarget, domain: AtlasDomain|nil): AtlasTarget|nil, string|nil }
function M.new(service)
	local provider_id = service.id
	local provider_name = service.name
	local default_host = service.default_host
	local resolver = {}

	---@param host string
	---@param owner string
	---@param repo string
	---@return string, string, string
	local function repository(host, owner, repo)
		local full_name = owner .. "/" .. repo
		local web_url = url.base_url(provider_id, host) .. "/" .. full_name
		return full_name, web_url, web_url .. ".git"
	end

	---@param value string
	---@param parsed AtlasParsedUrl|nil
	---@return AtlasTarget|nil, string|nil
	function resolver.resolve(value, parsed)
		if parsed == nil then
			return nil, nil
		end
		local base = url.configured_base(provider_id)
		if base == nil and default_host ~= nil then
			base = { host = default_host, path = "", remote = false }
		end
		if base == nil then
			return nil, nil
		end
		local git_transport = parsed.remote and value:lower():match("^https?://") == nil
		local host_matches = parsed.host == base.host
		if git_transport then
			host_matches = parsed.host:gsub(":%d+$", "") == base.host:gsub(":%d+$", "")
		end
		if not host_matches then
			return nil, nil
		end
		local host = git_transport and base.host or parsed.host
		local path = url.relative_path(parsed, base)
		if path == nil and parsed.remote then
			path = parsed.path
		end
		if path == nil then
			return nil, nil
		end

		if parsed.remote then
			path = path:gsub("%.git$", "")
			local owner, repo = path:match("^/([^/]+)/([^/]+)$")
			if owner == nil then
				return nil, "Unsupported " .. provider_name .. " remote. Expected owner/repository"
			end
			local full_name, web_url, repository_url = repository(host, owner, repo)
			return {
				provider = provider_id,
				domain = "pulls",
				entity = "repo",
				url = web_url,
				repository_url = repository_url,
				host = host,
				repo_full_name = full_name,
			}
		end

		local owner, repo, number, tail = path:match("^/([^/]+)/([^/]+)/pulls/(%d+)(.*)$")
		local domain, entity = "pulls", "pr"
		if owner == nil then
			owner, repo, number, tail = path:match("^/([^/]+)/([^/]+)/issues/(%d+)(.*)$")
			domain, entity = "issues", "issue"
		end
		if owner == nil then
			owner, repo, number, tail = path:match("^/([^/]+)/([^/]+)/actions/runs/(%d+)(.*)$")
			domain, entity = "pulls", "pipeline"
		end
		if owner == nil then
			owner, repo, number, tail = path:match("^/([^/]+)/([^/]+)/commit/(%x+)(.*)$")
			domain, entity = "pulls", "commit"
		end
		if owner then
			if not url.valid_tail(tail) then
				return nil, "Unsupported " .. provider_name .. " URL"
			end
			local id = entity ~= "commit" and tonumber(number) or number
			local full_name, _, repository_url = repository(host, owner, repo)
			return {
				provider = provider_id,
				domain = domain,
				entity = entity,
				url = value,
				repository_url = repository_url,
				host = host,
				repo_full_name = full_name,
				id = id,
			}
		end

		local section
		owner, repo, section = path:match("^/([^/]+)/([^/]+)/?([^/]*)")
		local page = ({
			issues = "issues",
			pulls = "pulls",
			actions = "builds",
			releases = "releases",
			tags = "tags",
			branches = "branches",
		})[section]
		if owner and (section == "" or page) then
			local full_name, web_url, repository_url = repository(host, owner, repo)
			return {
				provider = provider_id,
				domain = "pulls",
				entity = "repo",
				url = web_url,
				repository_url = repository_url,
				host = host,
				repo_full_name = full_name,
				page = page,
			}
		end

		return nil,
			"Unsupported " .. provider_name .. " URL. Expected a repository, issue, pull request, or pipeline URL"
	end

	---@param value string "#12", "12", "owner/repo#12" or a commit hash
	---@param target AtlasTarget
	---@param domain AtlasDomain|nil
	---@return AtlasTarget|nil, string|nil
	function resolver.reference(value, target, domain)
		if utils.looks_like_commit_hash(value) then
			return vim.tbl_extend("force", {}, target, {
				domain = "pulls",
				entity = "commit",
				url = (target.repository_url or target.url):gsub("%.git$", "") .. "/commit/" .. value,
				id = value,
			})
		end

		local repo_full_name, number = value:match("^([%w_.-]+/[%w_./-]+)#(%d+)$")
		number = number or value:match("^#?(%d+)$")
		if not number then
			return nil
		end

		domain = domain or target.domain
		return vim.tbl_extend("force", {}, target, {
			repo_full_name = repo_full_name or target.repo_full_name,
			domain = domain,
			entity = domain == "pulls" and "pr" or "issue",
			id = tonumber(number),
		})
	end

	return resolver
end

return M
