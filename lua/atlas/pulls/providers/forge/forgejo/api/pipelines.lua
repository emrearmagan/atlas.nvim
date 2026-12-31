local api = require("atlas.pulls.providers.forge.forgejo.api")
local service = require("atlas.providers.forge.forgejo.api")
local pipeline_utils = require("atlas.pulls.pipelines.utils")
local request_scope = require("atlas.core.requests")

---@class ForgejoPipelinesApi : ForgePipelinesApi
local M = require("atlas.pulls.providers.forge.api.pipelines").new(service, api.pullrequests)

---@param context PullsPipelineContext
---@param pipeline PullsPipeline
---@return string|nil
function M.parse_run_number(context, pipeline)
	return M.actions_run(context.repo_full_name, pipeline.url)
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
	return service.request("GET", M.repo_endpoint(context) .. "/actions/runs" .. service.query({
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
	end, { action = "Find pipeline run", repo = context.repo_full_name })
end

---@param run table Actions run from the API.
---@return PullsPipeline
local function map_run(run)
	local started_at = M.timestamp(run.started)
	local number = tostring(run.index_in_repo or "")
	local workflow = tostring(run.workflow_id or "")
	return {
		id = number,
		name = workflow ~= "" and workflow or ("Actions run #" .. number),
		state = M.state(run.status),
		url = service.absolute_url(run.html_url),
		number = tonumber(run.index_in_repo),
		commit = run.commit_sha,
		title = run.title,
		branch = run.prettyref,
		trigger = M.trigger(run.trigger_event or run.event),
		started_at = started_at,
		duration = pipeline_utils.duration(started_at, M.timestamp(run.stopped)),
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
	local base = M.repo_endpoint(context)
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
			return service.request(
				"GET",
				string.format("%s/actions/runs/%s/jobs", base, run_id),
				nil,
				done,
				{ action = "Fetch pipeline jobs", repo = context.repo_full_name, pipeline_id = run_id }
			)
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
					state = M.state(job.status),
					url = service.absolute_url(job.html_url),
					started_at = job.started_at,
					duration = pipeline_utils.duration(job.started_at, job.completed_at),
				})
			end
			local stage_state = #jobs > 0 and pipeline_utils.aggregate_state(jobs) or M.state(run.status)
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
	local endpoint = M.repo_endpoint(context)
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
	local endpoint = string.format("%s/actions/jobs/%d/logs", M.repo_endpoint(context), job_id)
	return service.request_text("GET", endpoint, function(raw, err)
		on_done(raw and { raw = raw } or nil, err)
	end, { action = "Fetch job log", repo = context.repo_full_name, job_id = job_id })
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
	local base = M.repo_endpoint(context)
	local requests = request_scope.new()
	requests.run(function(done)
		return resolve_run(context, pipeline, done)
	end, function(run, err)
		if err then
			on_done(false, err)
			return
		end
		requests.run(function(done)
			return service.request(
				"POST",
				string.format("%s/actions/runs/%s/cancel", base, run.id),
				nil,
				done,
				{ action = "Cancel pipeline", repo = context.repo_full_name, pipeline_id = run.id }
			)
		end, function(_, cancel_err)
			on_done(cancel_err == nil, cancel_err)
		end)
	end)
	return requests
end

return M
