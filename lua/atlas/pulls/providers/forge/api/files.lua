---@param service ForgeService
---@return ForgeFilesApi
local function new(service)
	local provider_id = service.id
	---@class ForgeFilesApi
	local M = {}

	---@param pr PullRequest
	---@return string|nil
	local function diffstat_cache_key(pr)
		local source = pr.source
		local destination = pr.destination
		local head = source.commit_hash
		local base = destination.commit_hash
		if head == "" or base == "" then
			return nil
		end
		return table.concat({
			provider_id .. ":pulls:diffstat",
			service.url_encode(service.base_url()),
			service.url_encode(pr.repo_full_name),
			tostring(pr.id),
			service.url_encode(head),
			service.url_encode(base),
		}, ":")
	end

	---@param pr PullRequest
	---@param opts { force_refresh: boolean|nil }|nil
	---@param on_done fun(entries: PullsDiffstatEntry[]|nil, err: string|nil)
	---@return { cancel: fun() }|nil
	function M.diffstat(pr, opts, on_done)
		opts = opts or {}
		local key = diffstat_cache_key(pr)
		if key and opts.force_refresh ~= true then
			local cached, ok = service.get_cache(key)
			if ok then
				on_done(cached, nil)
				return nil
			end
		end
		local endpoint = string.format(
			"/repos/%s/%s/pulls/%s/files",
			service.url_encode(pr.repo.owner),
			service.url_encode(pr.repo.repo_name),
			pr.id
		)
		return service.fetch_all(endpoint, nil, {}, function(raw, err)
			if err then
				on_done(nil, err)
				return
			end
			local entries = {}
			for _, file in ipairs(raw) do
				local status = tostring(file.status):lower()
				table.insert(entries, {
					status = status == "changed" and "modified" or (status == "deleted" and "removed" or status),
					path = file.filename,
					old_path = file.previous_filename,
					lines_added = file.additions,
					lines_removed = file.deletions,
				})
			end
			if key then
				service.set_cache(key, entries)
			end
			on_done(entries, nil)
		end, { action = "Fetch pull request files", repo = pr.repo_full_name, pr_id = pr.id })
	end

	return M
end

return { new = new }
