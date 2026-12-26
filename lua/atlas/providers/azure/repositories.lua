local M = {}

local config = require("atlas.config")
local json = require("atlas.core.json")
local request_scope = require("atlas.core.requests")
local service = require("atlas.providers.azure.client")

---@param repo AtlasRepository
---@return string
local function repo_endpoint(repo)
	return string.format(
		"/%s/_apis/git/repositories/%s",
		service.url_encode(repo.owner),
		service.url_encode(repo.repo_name)
	)
end

---@param repo AtlasRepository
---@return string
local function configured_readme_path(repo)
	local settings = ((config.options.pulls or {}).repo_config or {}).settings or {}
	local entry = settings[repo.id] or settings[repo.name] or {}
	return entry.readme or "README.md"
end

---@param on_done fun(repositories: table[]|nil, err: string|nil)
---@param opts { force_refresh?: boolean }|nil
---@return { cancel: fun() }|nil
function M.fetch_repositories(on_done, opts)
	opts = opts or {}
	return service.request_cached("repositories", config.cache_ttl("projects"), function(done)
		return service.request("GET", "/_apis/git/repositories", nil, function(result, err)
			if err then
				done(nil, err)
				return
			end
			done(result.value, nil)
		end, { action = "Fetch repositories" })
	end, on_done, { force_refresh = opts.force_refresh, silent_updates = true })
end

---@param raw table
---@return AtlasRepository
function M.to_repository(raw)
	local project = raw.project.name
	return {
		id = project .. "/" .. raw.name,
		name = raw.name,
		full_name = project .. "/" .. raw.name,
		owner = project,
		repo_name = raw.name,
		html_url = raw.webUrl,
	}
end

---@param repo AtlasRepository
---@param on_done fun(details: AtlasRepositoryDetails|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_details(repo, on_done)
	local endpoint = repo_endpoint(repo)
	local scope = request_scope.new()
	scope.run(function(done)
		return service.request("GET", endpoint, nil, done, {
			action = "Fetch repository details",
			repo = repo.id,
		})
	end, function(result, err)
		if err then
			on_done(nil, err)
			return
		end

		local details = M.to_repository(result)
		---@cast details AtlasRepositoryDetails
		details.size = result.size
		details.default_branch = (json.safe_str(result.defaultBranch) or ""):gsub("^refs/heads/", "")
		details.is_private = result.project.visibility == "private"
		if details.default_branch == "" then
			on_done(details, nil)
			return
		end

		local readme_path = configured_readme_path(repo)
		local query = service.build_query({
			path = readme_path,
			includeContent = true,
			["versionDescriptor.version"] = details.default_branch,
			["versionDescriptor.versionType"] = "branch",
		})
		scope.run(function(done)
			return service.request("GET", endpoint .. "/items" .. query, nil, done, {
				action = "Fetch repository README",
				repo = repo.id,
				path = readme_path,
			})
		end, function(item, readme_err)
			if not readme_err then
				details.readme = json.safe_str(item.content)
			end
			on_done(details, nil)
		end)
	end)
	return scope
end

---@generic T: { name: string }
---@param entries T[]
---@param search string|nil
---@return T[]
local function matching(entries, search)
	if not search or search == "" then
		return entries
	end
	local matches = {}
	for _, entry in ipairs(entries) do
		if entry.name:lower():find(search:lower(), 1, true) then
			matches[#matches + 1] = entry
		end
	end
	return matches
end

---@param repo AtlasRepository
---@param opts { cursor?: string, search?: string }
---@param on_done fun(branches: AtlasRepositoryBranch[]|nil, err: string|nil, next_cursor: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_branches(repo, opts, on_done)
	local endpoint = repo_endpoint(repo) .. "/stats/branches"
	return service.request("GET", endpoint, nil, function(result, err)
		if err then
			on_done(nil, err)
			return
		end

		local entries = {}
		for _, raw in ipairs(result.value) do
			table.insert(entries, {
				name = raw.name,
				hash = raw.commit.commitId,
				date = raw.commit.committer.date,
				message = raw.commit.comment,
				author = raw.commit.author.name,
			})
		end
		on_done(matching(entries, opts.search), nil)
	end, {
		action = "Fetch repository branches",
		repo = repo.id,
	})
end

---@param repo AtlasRepository
---@param opts { cursor?: string, search?: string }
---@param on_done fun(tags: AtlasRepositoryTag[]|nil, err: string|nil, next_cursor: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_tags(repo, opts, on_done)
	local endpoint = repo_endpoint(repo) .. "/refs"
	local params = { filter = "tags/", peelTags = true }
	local context = { action = "Fetch repository tags", repo = repo.id }
	return service.fetch_all(endpoint, params, context, function(values, err)
		if not values then
			on_done(nil, err)
			return
		end
		local tags = {}
		for _, raw in ipairs(values) do
			table.insert(tags, {
				name = raw.name:gsub("^refs/tags/", ""),
				hash = json.safe_str(raw.peeledObjectId) or raw.objectId,
				author = json.safe_table(raw.creator).displayName,
			})
		end
		on_done(matching(tags, opts.search), nil)
	end)
end

---@param repo AtlasRepositoryDetails
---@param branch AtlasRepositoryBranch
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.delete_branch(repo, branch, on_done)
	local endpoint = repo_endpoint(repo) .. "/refs"
	local payload = {
		{
			name = "refs/heads/" .. branch.name,
			oldObjectId = branch.hash,
			newObjectId = string.rep("0", 40),
		},
	}
	return service.request("POST", endpoint, payload, function(result, err)
		if err then
			on_done(false, err)
			return
		end
		local update = result.value[1]
		if not update.success then
			on_done(false, json.safe_str(update.customMessage) or update.updateStatus)
			return
		end
		on_done(true, nil)
	end, {
		action = "Delete repository branch",
		repo = repo.id,
		branch = branch.name,
	})
end

return M
