local M = {}

local config = require("atlas.config")
local request_scope = require("atlas.core.requests")
local service = require("atlas.providers.azure.client")
local mapper = require("atlas.pulls.providers.azure.api.mapper")

-- Azure calls PR updates "iterations". Pick the one matching the displayed commit
-- so comments use the code on screen, even if someone pushes while we're reviewing.
-- https://learn.microsoft.com/en-us/rest/api/azure/devops/git/pull-request-iterations/list?view=azure-devops-rest-7.1#gitpullrequestiteration
---@param pr PullRequest
---@param commit_hash string
---@param on_done fun(iteration: integer|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_iteration(pr, commit_hash, on_done)
	local endpoint = string.format(
		"/%s/_apis/git/repositories/%s/pullrequests/%s/iterations",
		service.url_encode(pr.repo.owner),
		service.url_encode(pr.repo.repo_name),
		tostring(pr.id)
	)
	return service.request("GET", endpoint, nil, function(result, err)
		if err then
			on_done(nil, err)
			return
		end
		for index = #result.value, 1, -1 do
			local iteration = result.value[index]
			if iteration.sourceRefCommit.commitId == commit_hash then
				on_done(iteration.id, nil)
				return
			end
		end
		on_done(nil, "Pull request iteration not found for commit: " .. commit_hash)
	end, { action = "Fetch pull request iteration", repo = pr.repo_full_name, id = pr.id })
end

---@param pr PullRequest
---@param iteration integer
---@param opts { force_refresh?: boolean }|nil
---@param on_done fun(files: DiffFile[]|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_file_diffs(pr, iteration, opts, on_done)
	local endpoint = string.format(
		"/%s/_apis/git/repositories/%s/pullrequests/%s/filesdiff",
		service.url_encode(pr.repo.owner),
		service.url_encode(pr.repo.repo_name),
		tostring(pr.id)
	)
	local cache_key = "file-diffs:" .. endpoint .. ":" .. tostring(iteration)

	return service.request_cached(cache_key, config.cache_ttl("details"), function(done)
		local files = {}
		local scope = request_scope.new()
		local context = { action = "Fetch pull request file diffs", repo = pr.repo_full_name, id = pr.id }

		---@param skip integer
		local function fetch_page(skip)
			local query =
				service.build_query({ iteration = iteration, baseIteration = 0, ["$top"] = 100, ["$skip"] = skip })
			scope.run(function(page_done)
				return service.request(
					"GET",
					endpoint .. query,
					nil,
					page_done,
					context,
					{ api_version = "7.2-preview.1" }
				)
			end, function(result, err)
				if err then
					done(nil, err)
					return
				end
				vim.list_extend(files, mapper.to_diff_files(result.fileDiffs))
				if #result.fileDiffs == 100 then
					fetch_page(skip + 100)
					return
				end
				done(files, nil)
			end)
		end

		fetch_page(0)
		return scope
	end, on_done, { force_refresh = (opts or {}).force_refresh, silent_updates = true })
end

---@param pr PullRequest
---@param opts { force_refresh?: boolean }|nil
---@param on_done fun(commits: PullsCommit[]|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_commits(pr, opts, on_done)
	local endpoint = string.format(
		"/%s/_apis/git/repositories/%s/pullrequests/%s/commits",
		service.url_encode(pr.repo.owner),
		service.url_encode(pr.repo.repo_name),
		tostring(pr.id)
	)
	local cache_key = "commits:" .. endpoint
	local context = { action = "Fetch pull request commits", repo = pr.repo_full_name, id = pr.id }
	return service.request_cached(cache_key, config.cache_ttl("details"), function(done)
		return service.fetch_all(endpoint, {}, context, function(values, err)
			if not values then
				done(nil, err)
				return
			end
			local commits = {}
			for _, raw in ipairs(values) do
				table.insert(commits, {
					hash = raw.commitId,
					short_hash = raw.commitId:sub(1, 8),
					message = raw.comment,
					author_name = raw.author.name,
					date = raw.author.date,
					html_url = raw.remoteUrl,
					statuses_url = string.format(
						"/%s/_apis/git/repositories/%s/commits/%s/statuses",
						service.url_encode(pr.repo.owner),
						service.url_encode(pr.repo.repo_name),
						raw.commitId
					),
				})
			end
			done(commits, nil)
		end)
	end, on_done, { force_refresh = (opts or {}).force_refresh, silent_updates = true })
end

---@param pr PullRequest
---@param method AtlasMergeMethod
---@param on_done fun(message: { title: string, body: string }|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_merge_message(pr, method, on_done)
	if method == "merge" then
		on_done({ title = pr.title, body = "" }, nil)
		return nil
	end

	return M.fetch_commits(pr, { force_refresh = true }, function(commits, err)
		if not commits then
			on_done(nil, err)
			return
		end
		if #commits == 1 then
			local message = vim.trim(commits[1].message):gsub("\r\n", "\n")
			local title, body = message:match("^([^\n]*)\n*(.*)$")
			on_done({ title = title, body = body }, nil)
			return
		end

		local messages = {}
		for i = #commits, 1, -1 do
			local text = vim.trim(commits[i].message):gsub("\r\n", "\n")
			messages[#messages + 1] = "* " .. text:gsub("\n([^\n])", "\n  %1")
		end
		on_done({ title = pr.title, body = table.concat(messages, "\n") }, nil)
	end)
end

return M
