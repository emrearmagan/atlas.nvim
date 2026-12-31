local pipeline_utils = require("atlas.pulls.pipelines.utils")
local request_scope = require("atlas.core.requests")

---@param service ForgeService
---@param pullrequests ForgePullRequestsApi
---@return ForgePipelinesApi
local function new(service, pullrequests)
	---@class ForgePipelinesApi
	---@field fetch_pipeline fun(context: PullsPipelineContext, pipeline: PullsPipeline, on_done: fun(pipeline: PullsPipeline|nil, err: string|nil)): { cancel: fun() }|nil Added by the Gitea and Forgejo modules.
	local M = {}

	---@param slug string|nil
	---@param value string|nil
	---@return string|nil run, string|nil run_url, string|nil job_id
	function M.actions_run(slug, value)
		local owner, repo = tostring(slug or ""):match("^([^/]+)/([^/]+)$")
		local url = service.absolute_url(value)
		if not owner or not url then
			return nil, nil
		end
		url = assert(url:match("^[^?#]+"))
		local prefix = string.format("%s/%s/%s/actions/runs/", service.base_url(), owner, repo)
		if url:sub(1, #prefix) ~= prefix then
			return nil, nil
		end
		local run, tail = url:sub(#prefix + 1):match("^(%d+)(.*)$")
		local job_id = tail and tail:match("^/jobs/(%d+)/?$")
		if not run or (tail ~= "" and tail ~= "/" and not job_id) then
			return nil, nil
		end
		return run, prefix .. run, job_id
	end

	---@param value string|nil
	---@param conclusion string|nil
	---@return PullsPipelineState
	function M.state(value, conclusion)
		local result = (conclusion or ""):lower()
		if result == "" then
			result = (value or ""):lower()
		end
		if result == "success" then
			return "SUCCESSFUL"
		elseif result == "failure" or result == "error" or result == "warning" then
			return "FAILED"
		elseif
			result == "pending"
			or result == "queued"
			or result == "in_progress"
			or result == "waiting"
			or result == "running"
			or result == "blocked"
			or result == "cancelling"
		then
			return "INPROGRESS"
		elseif result == "cancelled" or result == "canceled" then
			return "CANCELED"
		elseif result == "skipped" then
			return "SKIPPED"
		end
		return "UNKNOWN"
	end

	---@param value string|nil
	---@return string|nil
	function M.timestamp(value)
		if
			value == nil
			or value == ""
			or value:match("^0001%-01%-01T00:00:00")
			or value:match("^1970%-01%-01T00:00:00")
		then
			return nil
		end
		return value
	end

	---@param event string|nil
	---@return string|nil
	function M.trigger(event)
		return event and event ~= "" and (event:gsub("_", " ")) or nil
	end

	---@param context PullsPipelineContext
	---@return string
	function M.repo_endpoint(context)
		local owner, repo = context.repo_full_name:match("^([^/]+)/([^/]+)$")
		return string.format("/repos/%s/%s", service.url_encode(owner), service.url_encode(repo))
	end

	---@param raw table
	---@param index integer
	---@return PullsPipeline
	local function external_pipeline(raw, index)
		local context = raw.context or ""
		local id = tostring(raw.id or "")
		local name = context ~= "" and context or (raw.description or "")
		return {
			id = "status:" .. (id ~= "" and id or (context ~= "" and context or tostring(index))),
			name = name ~= "" and name or "Commit status",
			state = M.state(raw.status),
			url = service.absolute_url(raw.target_url),
			stages = {},
		}
	end

	---@param result table[]
	---@param slug string|nil
	---@return PullsPipeline[]
	local function map(result, slug)
		local pipelines = {}
		local actions_runs = {}

		for index, raw in ipairs(result) do
			local target_url = service.absolute_url(raw.target_url)
			local run, run_url, job_id = M.actions_run(slug, target_url)
			if not run then
				table.insert(pipelines, external_pipeline(raw, index))
			else
				local context = raw.context or ""
				local workflow, job_name = context:match("^(.-)%s+/%s+(.+)$")
				local pipeline = actions_runs[run]
				if not pipeline then
					pipeline = {
						id = run,
						name = workflow or ("Actions run #" .. run),
						state = "UNKNOWN",
						url = run_url,
						stages = {
							{
								name = nil,
								state = "UNKNOWN",
								jobs = {},
							},
						},
					}
					actions_runs[run] = pipeline
					table.insert(pipelines, pipeline)
				end

				table.insert(pipeline.stages[1].jobs, {
					id = job_id or string.format("summary:%s:%s:%d", run, tostring(raw.id or context), index),
					name = job_name or (context ~= "" and context or "Job"),
					state = M.state(raw.status),
					url = target_url,
				})
			end
		end

		for _, pipeline in ipairs(pipelines) do
			local stage = pipeline.stages[1]
			if stage and #stage.jobs > 0 then
				stage.state = pipeline_utils.aggregate_state(stage.jobs)
				pipeline.state = stage.state
			end
		end
		return pipelines
	end

	---@param context PullsPipelineContext
	---@param opts { force_refresh?: boolean }|nil
	---@param on_done fun(pipelines: PullsPipeline[]|nil, err: string|nil)
	---@return { cancel: fun() }|nil
	function M.fetch(context, opts, on_done)
		opts = opts or {}
		local target = context.target
		local pr = type(target) == "table" and target.source and target or nil
		local branch = type(target) == "string" and target or nil
		if not pr and (not branch or branch == "") then
			on_done(nil, "Invalid " .. service.name .. " pipeline target")
			return nil
		end
		local requests = request_scope.new()
		local function fetch_statuses(sha)
			local endpoint = string.format("%s/commits/%s/status", M.repo_endpoint(context), service.url_encode(sha))
			requests.run(function(done)
				return service.request(
					"GET",
					endpoint,
					nil,
					done,
					{ action = "Fetch commit statuses", repo = context.repo_full_name }
				)
			end, function(raw, err)
				if err then
					on_done(nil, err)
					return
				end
				local statuses = type(raw.statuses) == "table" and raw.statuses or {}
				local tasks = {}
				for index, item in ipairs(map(statuses, context.repo_full_name)) do
					tasks[index] = function(done)
						return M.fetch_pipeline(context, item, function(detailed, detail_err)
							-- Status links remain useful when Actions details are inaccessible.
							-- Browser job indexes must never be used as API job IDs.
							if detail_err then
								done(vim.tbl_extend("force", {}, item, { stages = {} }), nil)
							else
								done(detailed, nil)
							end
						end)
					end
				end
				requests.all(tasks, function(items)
					on_done(items, nil)
				end)
			end)
		end

		if branch then
			fetch_statuses(branch)
		elseif pr.source.commit_hash ~= "" then
			fetch_statuses(pr.source.commit_hash)
		else
			-- Global search omits the source SHA, so load the selected PR first.
			requests.run(function(done)
				return pullrequests.fetch_by_refs({ pr }, { force_refresh = opts.force_refresh }, done)
			end, function(pulls, err)
				local selected = pulls and pulls[1]
				local sha = selected and selected.source.commit_hash or ""
				if err or sha == "" then
					on_done(nil, err or ("Unable to load " .. service.name .. " pull request revisions"))
					return
				end
				fetch_statuses(sha)
			end)
		end
		return requests
	end

	---@param commit PullsCommit
	---@param opts { force_refresh: boolean|nil }|nil
	---@param on_done fun(status: string|nil, url: string|nil, err: string|nil)
	---@return { cancel: fun() }|nil
	function M.fetch_commit_status(commit, opts, on_done)
		local endpoint = tostring(commit.statuses_url or "")
		if endpoint == "" then
			on_done("unknown", nil, nil)
			return nil
		end
		local cache_key = service.id .. ":commit:status:" .. endpoint
		if not (opts or {}).force_refresh then
			local cached, ok = service.get_cache(cache_key)
			if ok then
				on_done(cached.status, cached.url, nil)
				return nil
			end
		end

		return service.request("GET", endpoint, nil, function(raw, err)
			if err then
				on_done(nil, nil, err)
				return
			end
			local statuses = type(raw.statuses) == "table" and raw.statuses or {}
			local pipelines = map(statuses, nil)
			local url
			for _, pipeline in ipairs(pipelines) do
				url = url or pipeline.url
			end
			local status = pipeline_utils.aggregate_state(pipelines):lower()
			service.set_cache(cache_key, { status = status, url = url })
			on_done(status, url, nil)
		end, { action = "Fetch commit status" })
	end

	return M
end

return { new = new }
