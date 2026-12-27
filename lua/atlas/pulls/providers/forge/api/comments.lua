local mapping = require("atlas.providers.forge.mapping")
local request_scope = require("atlas.core.requests")

---@param value table
---@return string|nil
local function review_id(value)
	local id = value.review_id
	return id and id > 0 and tostring(id) or nil
end

---@param entries PullsActivityEntry[]
---@return PullsActivityEntry[]
local function squash_pushes(entries)
	local result, current, count, commit_ids = {}, nil, 0, {}
	local function add(entry)
		for _, id in ipairs(entry._commit_ids) do
			id = tostring(id)
			if id ~= "" and not commit_ids[id] then
				commit_ids[id] = true
				count = count + 1
			end
		end
	end
	local function flush()
		if not current then
			return
		end
		current.label = string.format("pushed %d commit%s", count, count == 1 and "" or "s")
		current._commit_ids = nil
		table.insert(result, current)
		current, count, commit_ids = nil, 0, {}
	end
	for _, entry in ipairs(entries) do
		local entry_count = entry.kind == "update"
				and tonumber(tostring(entry.label or ""):match("^pushed (%d+) commit"))
			or nil
		if entry_count then
			if current and current.actor and entry.actor and current.actor.id == entry.actor.id then
				add(entry)
				current.date = entry.date
			else
				flush()
				current = entry
				add(entry)
			end
		else
			flush()
			table.insert(result, entry)
		end
	end
	flush()
	return result
end

---@param service ForgeService
---@param mapper ForgePullMapper
---@param pullrequests ForgePullRequestsApi
---@param reviews ForgeReviewsApi
---@return ForgePullCommentsApi
local function new(service, mapper, pullrequests, reviews)
	---@class ForgePullCommentsApi
	local M = {}

	---@param pr PullRequest
	---@return string
	local function endpoint(pr)
		return string.format("/repos/%s/%s", service.url_encode(pr.repo.owner), service.url_encode(pr.repo.repo_name))
	end

	---@param base string
	---@param pr PullRequest
	---@param timeline table[]
	---@param on_done fun(result: { timeline: table[], reviews: table<string, table> }|nil, err: string|nil)
	---@return { cancel: fun() }|nil
	local function enrich_review_events(base, pr, timeline, on_done)
		local has_reviews = false
		for _, value in ipairs(timeline) do
			if tostring(value.type or ""):lower() == "review" then
				has_reviews = true
				break
			end
		end
		if not has_reviews then
			on_done({ timeline = timeline, reviews = {} }, nil)
			return nil
		end

		return service.fetch_all(string.format("%s/pulls/%s/reviews", base, pr.id), nil, nil, function(raw_reviews, err)
			if err then
				on_done(nil, err)
				return
			end
			local by_id = {}
			for _, review in ipairs(raw_reviews) do
				if review.id ~= nil then
					by_id[tostring(review.id)] = review
				end
			end
			local last_review_event = {}
			for index, value in ipairs(timeline) do
				if tostring(value.type or ""):lower() == "review" then
					local id = review_id(value)
					if id then
						last_review_event[id] = index
					end
				end
			end

			local result = {}
			for index, value in ipairs(timeline) do
				local id = review_id(value)
				if id == nil or last_review_event[id] == index then
					table.insert(result, value)
				end
			end
			on_done({ timeline = result, reviews = by_id }, nil)
		end, { action = "Fetch pull request reviews", repo = pr.repo_full_name, pr_id = pr.id })
	end

	---@param pr PullRequest
	---@param opts { force_refresh: boolean|nil }|nil
	---@param on_done fun(conversation: PullsConversation|nil, err: string|nil)
	---@return { cancel: fun() }|nil
	function M.fetch(pr, opts, on_done)
		local base = endpoint(pr)
		local requests = request_scope.new()
		requests.all({
			timeline = function(done)
				return service.fetch_all(
					string.format("%s/issues/%s/timeline", base, pr.id),
					nil,
					nil,
					done,
					{ action = "Fetch pull request timeline", repo = pr.repo_full_name, pr_id = pr.id }
				)
			end,
			details = function(done)
				return pullrequests.get(pr, opts or {}, done)
			end,
		}, function(values, errors)
			if errors.timeline then
				on_done(nil, errors.timeline)
				return
			end
			requests.run(function(done)
				return enrich_review_events(base, pr, values.timeline, done)
			end, function(enriched, review_err)
				if review_err then
					on_done(nil, review_err)
					return
				end
				local comments, events = {}, {}
				for _, value in ipairs(enriched.timeline) do
					local event = tostring(value.type or ""):lower()
					if event == "comment" then
						table.insert(comments, mapper.to_comment(value, pr))
					else
						local id = review_id(value)
						local activity = mapper.to_activity(value, id and enriched.reviews[id] or nil)
						if activity then
							table.insert(events, activity)
						end
					end
				end
				events = squash_pushes(events)

				local details = values.details
				local description = details
					and {
						id = "description",
						author = pr.author,
						author_roles = mapping.author_roles(pr.author.username, pr.author.username, pr.repo_full_name),
						body = details.description,
						created_at = pr.created_on,
						reactions = details.reactions,
						url = pr.link.html,
					}
				-- TODO: Figure out how the fuck to load reactions without N+1 requests.
				on_done(
					{ description = description, comments = comments, reviews = {}, activities = events },
					errors.details
				)
			end)
		end)
		return requests
	end

	function M.add(pr, content, opts, on_done)
		local base = endpoint(pr)
		if vim.trim(content) == "" then
			on_done(nil, "Comment cannot be empty")
			return nil
		end
		local parent = opts and opts.parent or nil
		if parent and parent.inline then
			if service.id == "forgejo" then
				on_done(nil, "Forgejo does not support replies to review comments through its API")
				return nil
			end
			if opts and opts.pending == true then
				on_done(nil, "Gitea does not support pending replies to review comments")
				return nil
			end
			local root_id = parent.parent_id or parent.id
			return service.request(
				"POST",
				string.format("%s/pulls/%s/comments/%s/replies", base, pr.id, root_id),
				{ body = content },
				function(raw, err)
					if err then
						on_done(nil, err)
						return
					end
					local created = mapper.to_comment(raw, pr)
					created.parent_id = parent.parent_id or parent.id
					created.inline = created.inline or parent.inline
					created.hunk = created.hunk or parent.hunk
					created.outdated = parent.outdated
					on_done(created, nil)
				end,
				{ action = "Reply to review comment", repo = pr.repo_full_name, pr_id = pr.id }
			)
		end
		if opts and opts.file then
			on_done(nil, service.name .. " does not support file-level review comments")
			return nil
		end
		if opts and opts.inline then
			return reviews.add(pr, content, opts.inline, opts, on_done)
		end
		return service.request(
			"POST",
			string.format("%s/issues/%s/comments", base, pr.id),
			{ body = content },
			function(raw, err)
				if err then
					on_done(nil, err)
					return
				end
				on_done(mapper.to_comment(raw, pr), nil)
			end,
			{ action = "Add pull request comment", repo = pr.repo_full_name, pr_id = pr.id }
		)
	end

	---@param pr PullRequest
	---@param root PullsComment
	---@param resolved boolean
	---@param on_done fun(ok: boolean, err: string|nil)
	---@return { cancel: fun() }|nil
	function M.set_thread_resolved(pr, root, resolved, on_done)
		if not root.inline then
			on_done(false, "Invalid " .. service.name .. " review thread")
			return nil
		end
		local action = resolved and "resolve" or "unresolve"
		return service.request(
			"POST",
			string.format("%s/pulls/comments/%s/%s", endpoint(pr), root.parent_id or root.id, action),
			nil,
			function(_, err)
				on_done(err == nil, err)
			end,
			{
				action = resolved and "Resolve review thread" or "Unresolve review thread",
				repo = pr.repo_full_name,
				pr_id = pr.id,
			}
		)
	end

	function M.edit(pr, comment, content, on_done)
		return service.request("PATCH", string.format("%s/issues/comments/%s", endpoint(pr), comment.id), {
			body = content,
		}, function(_, err)
			if err then
				on_done(nil, err)
				return
			end
			on_done(vim.tbl_extend("force", comment, { body = content }), nil)
		end, { action = "Edit pull request comment", repo = pr.repo_full_name, pr_id = pr.id })
	end

	function M.delete(pr, comment, on_done)
		local target = string.format("%s/issues/comments/%s", endpoint(pr), comment.id)
		if comment.inline and service.id == "forgejo" then
			local id = tostring(comment.thread_id or "")
			if not id:match("^%d+$") then
				on_done(false, "Invalid Forgejo review comment")
				return nil
			end
			target = string.format("%s/pulls/%s/reviews/%s/comments/%s", endpoint(pr), pr.id, id, comment.id)
		end
		return service.request("DELETE", target, nil, function(_, err)
			on_done(err == nil, err)
		end, { action = "Delete pull request comment", repo = pr.repo_full_name, pr_id = pr.id })
	end

	---@param pr PullRequest
	---@param comment PullsComment
	---@return string
	local function reactions_endpoint(pr, comment)
		if comment.id == "description" then
			return string.format("%s/issues/%s/reactions", endpoint(pr), pr.id)
		end
		return string.format("%s/issues/comments/%s/reactions", endpoint(pr), comment.id)
	end

	---@param pr PullRequest
	---@param comment PullsComment
	---@param key string
	---@param on_done fun(ok: boolean, err: string|nil)
	function M.add_reaction(pr, comment, key, on_done)
		return service.request("POST", reactions_endpoint(pr, comment), { content = key }, function(_, err)
			on_done(err == nil, err)
		end, { action = "Add comment reaction", repo = pr.repo_full_name, pr_id = pr.id })
	end

	---@param pr PullRequest
	---@param comment PullsComment
	---@param key string
	---@param on_done fun(ok: boolean, err: string|nil)
	function M.remove_reaction(pr, comment, key, on_done)
		return service.request("DELETE", reactions_endpoint(pr, comment), { content = key }, function(_, err)
			on_done(err == nil, err)
		end, { action = "Remove comment reaction", repo = pr.repo_full_name, pr_id = pr.id })
	end

	return M
end

return { new = new }
