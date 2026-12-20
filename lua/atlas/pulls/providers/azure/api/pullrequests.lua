local M = {}

local service = require("atlas.providers.azure.client")
local mapper = require("atlas.pulls.providers.azure.api.mapper")
local users_api = require("atlas.providers.azure.users")
local reviews_api = require("atlas.pulls.providers.azure.api.reviews")
local request_scope = require("atlas.core.requests")

---@param ref PullRequestRef
---@return string
local function pullrequest_endpoint(ref)
	local project, repository = ref.repo_full_name:match("^([^/]+)/(.+)$")
	return string.format(
		"/%s/_apis/git/repositories/%s/pullrequests/%s",
		service.url_encode(project),
		service.url_encode(repository),
		tostring(ref.id)
	)
end

---@param ref PullRequestRef
---@param opts { force_refresh?: boolean }|nil
---@param on_done fun(result: table|nil, err: string|nil)
---@return { cancel: fun() }|nil
local function fetch_raw_pullrequest(ref, opts, on_done)
	opts = opts or {}
	local endpoint = pullrequest_endpoint(ref)
	local cache_key = "pullrequest:" .. endpoint
	if not opts.force_refresh then
		local cached, ok = service.get_cache(cache_key)
		if ok then
			on_done(cached, nil)
			return nil
		end
	end

	return service.request("GET", endpoint, nil, function(result, err)
		if err then
			on_done(nil, err)
			return
		end
		service.set_cache(cache_key, result)
		on_done(result, nil)
	end, { action = "Fetch pull request", repo = ref.repo_full_name, id = ref.id })
end

---@param view AtlasAzurePullsViewConfig
---@param opts { force_refresh?: boolean, pagelen: integer, state: string, skip?: integer, user_id?: string }
---@param on_done fun(page: PullsPage, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_pullrequests(view, opts, on_done)
	local skip = opts.skip or 0
	local params = {
		["searchCriteria.status"] = opts.state,
		["$top"] = opts.pagelen,
		["$skip"] = skip,
	}
	local scope = view.scope or "assigned_to_me"
	if scope == "assigned_to_me" then
		params["searchCriteria.reviewerId"] = opts.user_id
	elseif scope == "created_by_me" then
		params["searchCriteria.creatorId"] = opts.user_id
	end
	for key, value in pairs(view.extra_params or {}) do
		if key ~= "searchCriteria.status" and key ~= "$top" and key ~= "$skip" then
			params[key] = value
		end
	end

	local endpoint = "/" .. service.url_encode(view.project) .. "/_apis/git"
	if view.repository and view.repository ~= "" then
		endpoint = endpoint .. "/repositories/" .. service.url_encode(view.repository)
	end
	endpoint = endpoint .. "/pullrequests" .. service.build_query(params)

	local cache_key = "pullrequests:" .. endpoint
	if not opts.force_refresh then
		local cached, ok = service.get_cache(cache_key)
		if ok then
			on_done(cached, nil)
			return nil
		end
	end

	return service.request("GET", endpoint, nil, function(result, err)
		if err then
			on_done({ items = {} }, err)
			return
		end
		local page = {
			items = mapper.to_pull_requests(result.value),
			next_cursor = #result.value == opts.pagelen and { [opts.state] = tostring(skip + opts.pagelen) } or nil,
		}
		service.set_cache(cache_key, page)
		on_done(page, nil)
	end, { action = "List pull requests" })
end

---@param pages table<string, PullsPage>
---@return PullRequest[]
local function merge_results(pages)
	local pulls = {}
	for _, page in pairs(pages) do
		vim.list_extend(pulls, page.items)
	end
	table.sort(pulls, function(left, right)
		return left.updated_on > right.updated_on
	end)
	return pulls
end

---@param view AtlasAzurePullsViewConfig
---@param api_states string[]
---@param opts PullsFetchOpts
---@param on_done fun(page: PullsPage, err: string[]|nil)
---@return { cancel: fun() }|nil
function M.fetch_states(view, api_states, opts, on_done)
	if not view.project or view.project == "" then
		on_done({ items = {} }, { "Azure pull request views require a project" })
		return nil
	end

	local states = {}
	for _, state in ipairs(api_states) do
		if opts.cursor == nil or opts.cursor[state] ~= nil then
			table.insert(states, state)
		end
	end

	local scope = request_scope.new()
	local function fetch_pages(user_id)
		local starts = {}
		for _, state in ipairs(states) do
			local planned_state = state
			starts[planned_state] = function(done)
				return M.fetch_pullrequests(view, {
					force_refresh = opts.force_refresh,
					pagelen = opts.pagelen or 50,
					state = planned_state,
					skip = opts.cursor and tonumber(opts.cursor[planned_state]) or nil,
					user_id = user_id,
				}, done)
			end
		end
		scope.all(starts, function(pages, errors)
			local collected_errors = {}
			local next_cursor = {}
			for _, state in ipairs(states) do
				if errors[state] then
					table.insert(collected_errors, errors[state])
				elseif pages[state].next_cursor then
					next_cursor[state] = pages[state].next_cursor[state]
				end
			end
			on_done({
				items = merge_results(pages),
				next_cursor = next(next_cursor) and next_cursor or nil,
			}, #collected_errors > 0 and collected_errors or nil)
		end)
	end

	if view.scope == "all" then
		fetch_pages(nil)
	else
		scope.run(users_api.fetch_user, function(user, err)
			if err then
				on_done({ items = {} }, { err })
				return
			end
			fetch_pages(user.id)
		end)
	end
	return scope
end

---@param refs PullRequestRef[]
---@param opts PullsFetchOpts
---@param on_done fun(pulls: PullRequest[], err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_by_refs(refs, opts, on_done)
	local scope = request_scope.new()
	local starts = {}
	for index, ref in ipairs(refs) do
		starts[index] = function(done)
			return fetch_raw_pullrequest(ref, opts, done)
		end
	end
	scope.all(starts, function(results, errors)
		local pulls = {}
		for index = 1, #refs do
			if errors[index] then
				on_done({}, errors[index])
				return
			end
			table.insert(pulls, mapper.to_pull_request(results[index]))
		end
		on_done(pulls, nil)
	end)
	return scope
end

---@param ref PullRequestRef
---@param opts { force_refresh?: boolean }|nil
---@param on_done fun(details: PullRequestDetails|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_pullrequest(ref, opts, on_done)
	opts = opts or {}
	local endpoint = pullrequest_endpoint(ref)
	local cache_key = "pullrequest:details:" .. endpoint
	if not opts.force_refresh then
		local cached, ok = service.get_cache(cache_key)
		if ok then
			on_done(cached, nil)
			return nil
		end
	end

	local scope = request_scope.new()
	scope.all({
		pullrequest = function(done)
			return fetch_raw_pullrequest(ref, opts, done)
		end,
		labels = function(done)
			return service.request("GET", endpoint .. "/labels", nil, done, {
				action = "Fetch pull request labels",
				repo = ref.repo_full_name,
				id = ref.id,
			})
		end,
	}, function(results, errors)
		local err = errors.pullrequest or errors.labels
		if err then
			on_done(nil, err)
			return
		end
		local details = mapper.to_pull_request_details(results.pullrequest, results.labels.value)
		service.set_cache(cache_key, details)
		on_done(details, nil)
	end)
	return scope
end

---@param opts PullsCreatePROpts
---@param on_done fun(result: PullsCreatePRResult|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.create_pr(opts, on_done)
	local project, repository = opts.repo_slug:match("^([^/]+)/(.+)$")
	local reviewers = {}
	for _, reviewer in ipairs(opts.reviewers or {}) do
		table.insert(reviewers, { id = reviewer.provider_id })
	end
	local endpoint = string.format(
		"/%s/_apis/git/repositories/%s/pullrequests",
		service.url_encode(project),
		service.url_encode(repository)
	)
	local body = {
		title = opts.title,
		description = opts.body,
		sourceRefName = "refs/heads/" .. opts.head,
		targetRefName = "refs/heads/" .. opts.base,
		isDraft = opts.draft == true,
		reviewers = reviewers,
	}

	local scope = request_scope.new()
	local function submit()
		scope.run(function(done)
			return service.request("POST", endpoint, body, done, {
				action = "Create PR",
				repo = opts.repo_slug,
				head = opts.head,
				base = opts.base,
			})
		end, function(result, err)
			if err then
				on_done(nil, err)
				return
			end
			local pr = mapper.to_pull_request(result)
			on_done({ id = pr.id, url = pr.link.html, message = "PR created" }, nil)
		end)
	end

	local head_slug = opts.head_repo_slug
	if not head_slug or head_slug == "" or head_slug == opts.repo_slug then
		submit()
		return scope
	end

	local fork_project, fork_repository = head_slug:match("^([^/]+)/(.+)$")
	local fork_endpoint = string.format(
		"/%s/_apis/git/repositories/%s",
		service.url_encode(fork_project),
		service.url_encode(fork_repository)
	)
	scope.run(function(done)
		return service.request("GET", fork_endpoint, nil, done, { action = "Fetch fork repository", repo = head_slug })
	end, function(result, err)
		if err then
			on_done(nil, err)
			return
		end
		body.forkSource = { repository = { id = result.id } }
		submit()
	end)
	return scope
end

---@param opts { repo_slug: string, pr: PullRequest|nil }
---@param on_done fun(reviewers: PullsReviewerCandidate[]|nil, err: string|nil)
---@return AtlasRequestScope
function M.fetch_reviewer_candidates(opts, on_done)
	local project = opts.repo_slug:match("^([^/]+)/")
	local starts = {
		members = function(done)
			return users_api.fetch_project_members(project, done)
		end,
	}
	if opts.pr then
		starts.current = function(done)
			return reviews_api.fetch_reviewers(opts.pr, { force_refresh = true }, done)
		end
	end
	local scope = request_scope.new()
	scope.all(starts, function(values, errors)
		local err = errors.members or errors.current
		if err then
			on_done(nil, err)
			return
		end
		local reviewers = {}
		local by_id = {}
		for _, member in ipairs(values.members) do
			if not by_id[member.id] then
				local reviewer = {
					label = member.displayName,
					provider_id = member.id,
					selected = false,
				}
				by_id[member.id] = reviewer
				table.insert(reviewers, reviewer)
			end
		end
		for _, current in ipairs(values.current or {}) do
			local reviewer = by_id[current.provider_id]
			if reviewer then
				reviewer.selected = true
			else
				table.insert(reviewers, {
					label = current.name,
					provider_id = current.provider_id,
					selected = true,
				})
			end
		end
		on_done(reviewers, nil)
	end)
	return scope
end

---@param pr PullRequest
---@param selected PullsReviewerCandidate[]
---@param original PullsReviewerCandidate[]
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }
local function update_reviewers(pr, selected, original, on_done)
	local selected_ids = {}
	for _, reviewer in ipairs(selected) do
		selected_ids[reviewer.provider_id] = true
	end
	local original_ids = {}
	for _, reviewer in ipairs(original) do
		original_ids[reviewer.provider_id] = true
	end
	local added = {}
	for _, reviewer in ipairs(selected) do
		if not original_ids[reviewer.provider_id] then
			table.insert(added, { id = reviewer.provider_id })
		end
	end
	local endpoint = pullrequest_endpoint(pr) .. "/reviewers"
	local context = { action = "Update PR reviewers", repo = pr.repo_full_name, id = pr.id }
	local starts = {}
	if #added > 0 then
		starts.add = function(done)
			return service.request("POST", endpoint, added, done, context)
		end
	end
	for _, reviewer in ipairs(original) do
		local id = reviewer.provider_id
		if not selected_ids[id] then
			starts[id] = function(done)
				return service.request("DELETE", endpoint .. "/" .. service.url_encode(id), nil, done, context)
			end
		end
	end
	local scope = request_scope.new()
	scope.all(starts, function(_, errors)
		local _, err = next(errors)
		on_done(err == nil, err)
	end)
	return scope
end

---@param pr PullRequest
---@param on_done fun(labels: { name: string }[]|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_labels(pr, on_done)
	return service.request("GET", pullrequest_endpoint(pr) .. "/labels", nil, function(result, err)
		on_done(result and result.value or nil, err)
	end, { action = "Fetch pull request labels", repo = pr.repo_full_name, id = pr.id })
end

---@param pr PullRequest
---@param selected string[]
---@param original { name: string }[]
---@param on_done fun(ok: boolean, err: string|nil)
---@return AtlasRequestScope
function M.update_labels(pr, selected, original, on_done)
	local selected_names = {}
	for _, name in ipairs(selected) do
		selected_names[name] = true
	end
	local original_names = {}
	for _, label in ipairs(original) do
		original_names[label.name] = true
	end
	local endpoint = pullrequest_endpoint(pr) .. "/labels"
	local context = { action = "Update pull request labels", repo = pr.repo_full_name, id = pr.id }
	local starts = {}
	for name in pairs(selected_names) do
		if not original_names[name] then
			starts[name] = function(done)
				return service.request("POST", endpoint, { name = name }, done, context)
			end
		end
	end
	for name in pairs(original_names) do
		if not selected_names[name] then
			starts[name] = function(done)
				return service.request("DELETE", endpoint .. "/" .. service.url_encode(name), nil, done, context)
			end
		end
	end
	local scope = request_scope.new()
	scope.all(starts, function(_, errors)
		local _, err = next(errors)
		on_done(err == nil, err)
	end)
	return scope
end

---@param pr PullRequest
---@param fields table
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
local function update_pullrequest(pr, fields, on_done)
	return service.request("PATCH", pullrequest_endpoint(pr), fields, function(_, err)
		if err then
			on_done(false, err)
			return
		end
		on_done(true, nil)
	end, { action = "Update pull request", repo = pr.repo_full_name, id = pr.id })
end

---@param pr PullRequest
---@param opts PullsUpdatePROpts
---@param on_done fun(ok: boolean, err: string|nil)
---@return AtlasRequestScope
function M.update_pr(pr, opts, on_done)
	local scope = request_scope.new()
	local fields = {
		title = opts.title,
		description = opts.body,
		targetRefName = opts.base and "refs/heads/" .. opts.base or nil,
		isDraft = opts.draft,
	}
	local function update_fields()
		if next(fields) == nil then
			on_done(true, nil)
			return
		end
		scope.run(function(done)
			return update_pullrequest(pr, fields, done)
		end, function(ok, err)
			if ok then
				if opts.title then
					pr.title = opts.title
				end
				if opts.draft ~= nil then
					pr.state = opts.draft and "draft" or "open"
				end
			end
			on_done(ok, err)
		end)
	end
	if opts.reviewers then
		scope.run(function(done)
			return reviews_api.fetch_reviewers(pr, { force_refresh = true }, done)
		end, function(current, err)
			if err then
				on_done(false, err)
				return
			end
			scope.run(function(done)
				return update_reviewers(pr, opts.reviewers, current or {}, done)
			end, function(ok, update_err)
				if not ok then
					on_done(false, update_err)
					return
				end
				update_fields()
			end)
		end)
	else
		update_fields()
	end
	return scope
end

---@param pr PullRequest
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.decline(pr, on_done)
	return update_pullrequest(pr, { status = "abandoned" }, on_done)
end

---@param pr PullRequest
---@param opts PullsMergeOpts
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.merge(pr, opts, on_done)
	local message = opts.subject
	if message and opts.body and opts.body ~= "" then
		message = message .. "\n\n" .. opts.body
	end
	return update_pullrequest(pr, {
		status = "completed",
		lastMergeSourceCommit = { commitId = pr.source.commit_hash },
		completionOptions = {
			mergeStrategy = opts.method == "squash" and "squash" or "noFastForward",
			deleteSourceBranch = opts.delete_source_branch,
			mergeCommitMessage = message,
		},
	}, on_done)
end

---@param pr PullRequest
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.reopen(pr, on_done)
	return update_pullrequest(pr, { status = "active" }, on_done)
end

---@param repo_full_name string project/repo
---@param sha string
---@param on_done fun(id: integer|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch_commit_pull(repo_full_name, sha, on_done)
	local project, repo = repo_full_name:match("^(.-)/(.+)$")
	local endpoint = string.format(
		"/%s/_apis/git/repositories/%s/pullrequestquery",
		service.url_encode(project),
		service.url_encode(repo)
	)
	local body = { queries = { { type = "lastMergeCommit", items = { sha } }, { type = "commit", items = { sha } } } }
	return service.request("POST", endpoint, body, function(result, err)
		if not result then
			on_done(nil, err)
			return
		end

		local pulls = {}
		for _, entry in ipairs(result.results or {}) do
			vim.list_extend(pulls, entry[sha] or {})
		end
		local pull = pulls[1]
		for _, item in ipairs(pulls) do
			if item.status == "completed" then
				pull = item
				break
			end
		end
		on_done(pull and pull.pullRequestId, nil)
	end, { action = "Fetch commit pull request", repo = repo_full_name, sha = sha })
end

return M
