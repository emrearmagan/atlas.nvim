local api = require("atlas.pulls.providers.forge.forgejo.api")
local service = require("atlas.providers.forge.forgejo.api")
local pipeline_utils = require("atlas.pulls.pipelines.utils")
local pullrequests = api.pullrequests
local request_scope = require("atlas.core.requests")

local M = {}

---@param slug string|nil
---@param value string|nil
---@return string|nil run_number, string|nil run_url, string|nil job_id
local function actions_run(slug, value)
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
	local run_number, tail = url:sub(#prefix + 1):match("^(%d+)(.*)$")
	local job_id = tail and tail:match("^/jobs/(%d+)/?$")
	if not run_number or (tail ~= "" and tail ~= "/" and not job_id) then
		return nil, nil
	end
	return run_number, prefix .. run_number, job_id
end

---@param value string|nil
---@return PullsPipelineState
local function state(value)
	local result = tostring(value or ""):lower()
	if result == "success" then
		return "SUCCESSFUL"
	elseif result == "failure" or result == "error" then
		return "FAILED"
	elseif result == "pending" or result == "waiting" or result == "running" or result == "blocked" then
		return "INPROGRESS"
	elseif result == "cancelled" or result == "canceled" then
		return "CANCELED"
	elseif result == "skipped" then
		return "SKIPPED"
	elseif result == "warning" then
		return "STOPPED"
	end
	return "UNKNOWN"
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
		state = state(raw.status),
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
		local run_number, run_url, job_id = actions_run(slug, target_url)
		if not run_number then
			table.insert(pipelines, external_pipeline(raw, index))
		else
			local context = raw.context or ""
			local workflow, job_name = context:match("^(.-)%s+/%s+(.+)$")
			local pipeline = actions_runs[run_number]
			if not pipeline then
				pipeline = {
					id = run_number,
					name = workflow or ("Actions run #" .. run_number),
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
				actions_runs[run_number] = pipeline
				table.insert(pipelines, pipeline)
			end

			table.insert(pipeline.stages[1].jobs, {
				id = job_id or string.format("summary:%s:%s:%d", run_number, tostring(raw.id or context), index),
				name = job_name or (context ~= "" and context or "Job"),
				state = state(raw.status),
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
---@return string
local function repo_endpoint(context)
	local owner, repo = context.repo_full_name:match("^([^/]+)/([^/]+)$")
	return string.format("/repos/%s/%s", service.url_encode(owner), service.url_encode(repo))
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
		on_done(nil, "Invalid Forgejo pipeline target")
		return nil
	end
	local requests = request_scope.new()
	local function fetch_statuses(sha)
		local endpoint = string.format("%s/commits/%s/status", repo_endpoint(context), service.url_encode(sha))
		requests.run(function(done)
			return service.request("GET", endpoint, nil, done)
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
				on_done(nil, err or "Unable to load Forgejo pull request revisions")
				return
			end
			fetch_statuses(sha)
		end)
	end
	return requests
end

---@param commit PullsCommit
---@param _opts { force_refresh: boolean|nil }|nil
---@param on_done fun(status: string|nil, url: string|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_commit_status(commit, _opts, on_done)
	local endpoint = tostring(commit.statuses_url or "")
	if endpoint == "" then
		on_done("unknown", nil, nil)
		return nil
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
		on_done(pipeline_utils.aggregate_state(pipelines):lower(), url, nil)
	end)
end

---@param context PullsPipelineContext
---@param pipeline PullsPipeline
---@return string|nil
function M.parse_run_number(context, pipeline)
	return actions_run(context.repo_full_name, pipeline.url)
end

---@param context PullsPipelineContext
---@param pipeline PullsPipeline
---@param on_done fun(run: table|nil, err: string|nil)
---@return { cancel: fun() }|nil
local function resolve_run(context, pipeline, on_done)
	local run_number = M.parse_run_number(context, pipeline)
	if not run_number then
		on_done(nil, "Invalid Forgejo Actions run")
		return nil
	end
	local target = context.target
	local sha = type(target) == "table" and target.source and target.source.commit_hash or ""
	return service.request("GET", repo_endpoint(context) .. "/actions/runs" .. service.query({
		run_number = run_number,
		head_sha = sha ~= "" and sha or nil,
		limit = 1,
	}), nil, function(raw, err)
		if err then
			on_done(nil, err)
			return
		end
		local runs = type(raw.workflow_runs) == "table" and raw.workflow_runs or {}
		local run = runs[1]
		if
			not run
			or tostring(run.index_in_repo or "") ~= run_number
			or (sha ~= "" and tostring(run.commit_sha or "") ~= sha)
		then
			on_done(nil, "Forgejo Actions run not found")
			return
		end
		on_done(run, nil)
	end)
end

---@param value string|nil
---@return string|nil
local function timestamp(value)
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
local function trigger(event)
	return event and event ~= "" and (event:gsub("_", " ")) or nil
end

---@param run table Actions run from the API.
---@return PullsPipeline
local function map_run(run)
	local started_at = timestamp(run.started)
	local number = tostring(run.index_in_repo or "")
	local workflow = tostring(run.workflow_id or "")
	return {
		id = number,
		name = workflow ~= "" and workflow or ("Actions run #" .. number),
		state = state(run.status),
		url = service.absolute_url(run.html_url),
		number = tonumber(run.index_in_repo),
		commit = run.commit_sha,
		title = run.title,
		branch = run.prettyref,
		trigger = trigger(run.trigger_event or run.event),
		started_at = started_at,
		duration = pipeline_utils.duration(started_at, timestamp(run.stopped)),
		stages = {},
	}
end

---@param context PullsPipelineContext
---@param pipeline PullsPipeline
---@param on_done fun(pipeline: PullsPipeline|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_pipeline(context, pipeline, on_done)
	if not M.parse_run_number(context, pipeline) then
		on_done(pipeline, nil)
		return nil
	end
	local base = repo_endpoint(context)
	local requests = request_scope.new()
	requests.run(function(done)
		return resolve_run(context, pipeline, done)
	end, function(run, err)
		if err then
			on_done(nil, err)
			return
		end
		local run_id = tostring(run.id)
		requests.run(function(done)
			return service.request("GET", string.format("%s/actions/runs/%s/jobs", base, run_id), nil, done)
		end, function(raw, jobs_err)
			if jobs_err then
				on_done(nil, jobs_err)
				return
			end
			local jobs = {}
			for index, job in ipairs(raw) do
				local job_id = tostring(job.id or "")
				table.insert(jobs, {
					id = job_id ~= "" and job_id or string.format("job:%s:%d", run_id, index),
					name = tostring(job.name or "Job"),
					state = state(job.status),
					url = service.absolute_url(job.html_url),
					started_at = job.started_at,
					duration = pipeline_utils.duration(job.started_at, job.completed_at),
				})
			end
			local stage_state = #jobs > 0 and pipeline_utils.aggregate_state(jobs) or state(run.status)
			local detailed = vim.tbl_extend("force", {}, pipeline, map_run(run), {
				id = pipeline.id,
				name = tostring(run.name or "") ~= "" and tostring(run.name) or pipeline.name,
				url = pipeline.url,
				stages = {
					{ name = nil, state = stage_state, jobs = jobs },
				},
			})
			on_done(detailed, nil)
		end)
	end)
	return requests
end

---@param context PullsPipelineContext
---@param on_done fun(pipelines: PullsPipeline[]|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_history(context, on_done)
	local target = context.target
	local branch = type(target) == "string" and target or (target.source and target.source.branch) or target.branch
	if not branch or branch == "" then
		on_done(nil, "Forgejo build history needs a branch")
		return nil
	end
	local endpoint = repo_endpoint(context)
		.. "/actions/runs"
		.. service.query({ ref = "refs/heads/" .. branch, limit = 30 })
	return service.request("GET", endpoint, nil, function(raw, err)
		if err then
			on_done(nil, err)
			return
		end
		local runs = {}
		for _, run in ipairs(raw.workflow_runs or {}) do
			table.insert(runs, map_run(run))
		end
		on_done(runs, nil)
	end, { action = "Fetch workflow history", repo = context.repo_full_name })
end

---@param context PullsPipelineContext
---@param pipeline PullsPipeline
---@param job PullsPipelineJob
---@param on_done fun(log: PullsLog|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_job_log(context, pipeline, job, on_done)
	local job_id = tonumber(job.id)
	if M.parse_run_number(context, pipeline) == nil or job_id == nil then
		on_done(nil, "Invalid Forgejo Actions job")
		return nil
	end
	local endpoint = string.format("%s/actions/jobs/%d/logs", repo_endpoint(context), job_id)
	return service.request_text("GET", endpoint, function(raw, err)
		on_done(raw and { raw = raw } or nil, err)
	end)
end

---@param context PullsPipelineContext
---@param pipeline PullsPipeline
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.cancel(context, pipeline, on_done)
	if not M.parse_run_number(context, pipeline) then
		on_done(false, "Invalid Forgejo Actions run")
		return nil
	end
	local base = repo_endpoint(context)
	local requests = request_scope.new()
	requests.run(function(done)
		return resolve_run(context, pipeline, done)
	end, function(run, err)
		if err then
			on_done(false, err)
			return
		end
		requests.run(function(done)
			return service.request("POST", string.format("%s/actions/runs/%s/cancel", base, run.id), nil, done)
		end, function(_, cancel_err)
			on_done(cancel_err == nil, cancel_err)
		end)
	end)
	return requests
end

return M
