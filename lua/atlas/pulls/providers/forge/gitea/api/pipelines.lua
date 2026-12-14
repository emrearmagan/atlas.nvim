local api = require("atlas.pulls.providers.forge.gitea.api")
local service = require("atlas.providers.forge.gitea.api")
local pipeline_utils = require("atlas.pulls.pipelines.utils")
local request_scope = require("atlas.core.requests")

---@class GiteaPipelinesApi : ForgePipelinesApi
local M = require("atlas.pulls.providers.forge.api.pipelines").new(service, api.pullrequests)

---@param context PullsPipelineContext
---@param pipeline PullsPipeline
---@return integer|nil
function M.parse_run_id(context, pipeline)
	local id = tonumber(pipeline.id)
	if id ~= nil then
		return id
	end
	local run_id = M.actions_run(context.repo_full_name, pipeline.url)
	return tonumber(run_id)
end

---@param raw { jobs: table[] }
---@return PullsPipelineJob[]
local function map_jobs(raw)
	local jobs = {}
	for _, value in ipairs(raw.jobs or {}) do
		local started_at = M.timestamp(value.started_at)
		local completed_at = M.timestamp(value.completed_at)
		table.insert(jobs, {
			id = tostring(value.id or ""),
			name = tostring(value.name or "Job"),
			state = M.state(value.status, value.conclusion),
			url = service.absolute_url(value.html_url),
			started_at = started_at,
			duration = pipeline_utils.duration(started_at, completed_at),
		})
	end
	return jobs
end

---@param base string
---@param run_id integer
---@param on_done fun(raw: table|nil, err: string|nil)
---@return { cancel: fun() }
local function fetch_jobs(base, run_id, on_done)
	local page, jobs = 1, {}
	local requests = request_scope.new()

	local function fetch_page()
		local endpoint = string.format("%s/actions/runs/%d/jobs", base, run_id)
			.. service.query({ limit = 50, page = page })
		requests.run(function(done)
			return service.request("GET", endpoint, nil, done)
		end, function(raw, err)
			if err then
				on_done(nil, err)
				return
			end
			local values = type(raw.jobs) == "table" and raw.jobs or {}
			local total = tonumber(raw.total_count)
			vim.list_extend(jobs, values)
			if (total ~= nil and #jobs >= total) or #values == 0 then
				on_done({ total_count = total, jobs = jobs }, nil)
				return
			end
			page = page + 1
			fetch_page()
		end)
	end

	fetch_page()
	return requests
end

---@param run table Actions run from the API.
---@return PullsPipeline
local function map_run(run)
	local started_at = M.timestamp(run.started_at)
	local workflow = tostring(run.path or ""):match("^([^@]+)")
	return {
		id = tostring(run.id),
		name = workflow or ("Actions run #" .. tostring(run.run_number or run.id)),
		state = M.state(run.status, run.conclusion),
		url = service.absolute_url(run.html_url),
		number = tonumber(run.run_number),
		commit = run.head_sha,
		title = run.display_title,
		branch = run.head_branch,
		trigger = M.trigger(run.event),
		started_at = started_at,
		duration = pipeline_utils.duration(started_at, M.timestamp(run.completed_at)),
		stages = {},
	}
end

---@param context PullsPipelineContext
---@param pipeline PullsPipeline
---@param on_done fun(pipeline: PullsPipeline|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_pipeline(context, pipeline, on_done)
	local run_id = M.parse_run_id(context, pipeline)
	if run_id == nil then
		on_done(pipeline, nil)
		return nil
	end
	local base = M.repo_endpoint(context)
	local requests = request_scope.new()
	requests.all({
		run = function(done)
			return service.request("GET", string.format("%s/actions/runs/%d", base, run_id), nil, done)
		end,
		jobs = function(done)
			return fetch_jobs(base, run_id, done)
		end,
	}, function(values, errors)
		local err = errors.run or errors.jobs
		if err then
			on_done(nil, err)
			return
		end
		local jobs = map_jobs(values.jobs)
		local mapped = map_run(values.run)
		local result = vim.tbl_extend("force", {}, pipeline, mapped, {
			name = pipeline.name,
			url = pipeline.url or mapped.url,
			stages = {
				{
					name = nil,
					state = #jobs > 0 and pipeline_utils.aggregate_state(jobs) or mapped.state,
					jobs = jobs,
				},
			},
		})
		on_done(result, nil)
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
		on_done(nil, "Gitea build history needs a branch")
		return nil
	end
	local endpoint = M.repo_endpoint(context) .. "/actions/runs" .. service.query({ branch = branch, limit = 30 })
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
	if M.parse_run_id(context, pipeline) == nil or job_id == nil then
		on_done(nil, "Invalid Gitea Actions job")
		return nil
	end
	local endpoint = string.format("%s/actions/jobs/%d/logs", M.repo_endpoint(context), job_id)
	return service.request_text("GET", endpoint, function(raw, err)
		on_done(raw and { raw = raw } or nil, err)
	end)
end

---@param context PullsPipelineContext
---@param endpoint string
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
local function post_action(context, endpoint, on_done)
	return service.request("POST", M.repo_endpoint(context) .. endpoint, nil, function(_, err)
		on_done(err == nil, err)
	end)
end

---@param context PullsPipelineContext
---@param pipeline PullsPipeline
---@param failed_only boolean
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.rerun(context, pipeline, failed_only, on_done)
	local run_id = M.parse_run_id(context, pipeline)
	if run_id == nil then
		on_done(false, "Invalid Gitea Actions run")
		return nil
	end
	local action = failed_only and "rerun-failed-jobs" or "rerun"
	return post_action(context, string.format("/actions/runs/%d/%s", run_id, action), on_done)
end

---@param context PullsPipelineContext
---@param pipeline PullsPipeline
---@param job PullsPipelineJob
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.rerun_job(context, pipeline, job, on_done)
	local run_id = M.parse_run_id(context, pipeline)
	local job_id = tonumber(job.id)
	if run_id == nil or job_id == nil then
		on_done(false, "Invalid Gitea Actions job")
		return nil
	end
	return post_action(context, string.format("/actions/runs/%d/jobs/%d/rerun", run_id, job_id), on_done)
end

return M
