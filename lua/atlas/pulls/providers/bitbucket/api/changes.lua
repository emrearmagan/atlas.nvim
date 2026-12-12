local M = {}

local json = require("atlas.core.json")
local mapper = require("atlas.pulls.providers.bitbucket.api.mapper")
local service = require("atlas.providers.bitbucket.client")

---@param pr PullRequest
---@param opts { force_refresh: boolean|nil }|nil
---@param on_done fun(entries: PullsDiffstatEntry[]|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_diffstat(pr, opts, on_done)
	---@cast pr BitbucketPullRequest
	local diffstat_url = tostring(pr.links.diffstat or "")
	if diffstat_url == "" then
		on_done({}, nil)
		return nil
	end
	local fields = "values.status,values.lines_added,values.lines_removed,values.old.path,values.new.path,next"
	local sep = diffstat_url:find("?") and "&" or "?"
	local url = string.format("%s%sfields=%s", diffstat_url, sep, fields)
	local key = "bitbucket:pr:diffstat:" .. url
	if not (opts or {}).force_refresh then
		local cached, ok = service.get_cache(key)
		if ok then
			on_done(cached, nil)
			return nil
		end
	end

	return service.fetch_all_values(url, function(result, err)
		if err then
			on_done(nil, err)
			return
		end

		---@type PullsDiffstatEntry[]
		local entries = {}
		for _, item in ipairs(result.values or {}) do
			local new_file = json.safe_table(item.new)
			local old_file = json.safe_table(item.old)
			local status = tostring(item.status or ""):lower()
			if status == "" then
				status = "modified"
			end

			table.insert(entries, {
				status = status,
				path = tostring(new_file.path or old_file.path or ""),
				old_path = old_file.path and tostring(old_file.path) or nil,
				lines_added = tonumber(item.lines_added) or 0,
				lines_removed = tonumber(item.lines_removed) or 0,
			})
		end

		service.set_cache(key, entries)
		on_done(entries, nil)
	end, { action = "Fetch PR diffstat", repo = pr.repo_full_name, id = pr.id })
end

---@param pr PullRequest
---@param opts { force_refresh: boolean|nil }|nil
---@param on_done fun(commits: PullsCommit[]|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_commits(pr, opts, on_done)
	---@cast pr BitbucketPullRequest
	local commits_url = tostring(pr.links.commits or "")
	if commits_url == "" then
		on_done({}, nil)
		return nil
	end

	local force = (opts or {}).force_refresh == true
	local sep = commits_url:find("?") and "&" or "?"
	local fields = "values.hash,values.message,values.date,values.author.user.display_name,values.author.user.nickname"
		.. ",values.links.html.href,values.links.statuses.href,next"
	local url = string.format("%s%spagelen=%d&fields=%s", commits_url, sep, 50, fields)
	local key = "bitbucket:pr:commits:" .. url
	if not force then
		local cached, ok = service.get_cache(key)
		if ok then
			on_done(cached, nil)
			return nil
		end
	end

	return service.fetch_all_values(url, function(result, err)
		if err then
			on_done(nil, err)
			return
		end
		local commits = mapper.to_commits_list(result)
		service.set_cache(key, commits)
		on_done(commits, nil)
	end, { action = "Fetch PR commits", repo = pr.repo_full_name, id = pr.id })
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
