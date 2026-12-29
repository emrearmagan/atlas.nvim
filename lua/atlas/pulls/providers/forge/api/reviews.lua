local request_scope = require("atlas.core.requests")

---@param value integer|nil
---@return integer|nil
local function positive_line(value)
	return value and value > 0 and value or nil
end

---@param service ForgeService
---@param mapper ForgePullMapper
---@return ForgeReviewsApi
local function new(service, mapper)
	---@class ForgeReviewsApi
	local M = {}

	---@param pr PullRequest
	---@return string
	local function endpoint(pr)
		return string.format(
			"/repos/%s/%s/pulls/%s",
			service.url_encode(pr.repo.owner),
			service.url_encode(pr.repo.repo_name),
			pr.id
		)
	end

	---@param pr PullRequest
	---@param inline PullsInlineCommentPosition
	---@return { path: string, new_line: integer|nil, old_line: integer|nil, start_line: integer|nil, commit_id: string }|nil, string|nil
	local function comment_context(pr, inline)
		local path = inline.path
		local new_line = positive_line(inline.to)
		local old_line = positive_line(inline.from)
		local start_line = positive_line(new_line and inline.start_to or inline.start_from)
		local commit_id = tostring(inline.commit_hash or "")
		if commit_id == "" then
			commit_id = pr.source.commit_hash
		end
		if path == "" or (not new_line and not old_line) then
			return nil, "Invalid " .. service.name .. " inline comment position"
		end
		if commit_id == "" then
			return nil, "Missing source commit hash"
		end
		local context = {
			path = path,
			new_line = new_line,
			old_line = old_line,
			start_line = start_line,
			commit_id = commit_id,
		}
		return context, nil
	end

	---@param pr PullRequest
	---@param raw_comment table
	---@param commit_id string
	---@param opts PullsAddCommentOpts|nil
	---@param on_done fun(comment: PullsComment|nil, err: string|nil)
	---@return { cancel: fun() }|nil
	local function create_comment(pr, raw_comment, commit_id, opts, on_done)
		local base = endpoint(pr)
		local pending = opts and opts.pending == true or false
		local target_review = opts and opts.review or nil
		if not pending and target_review and target_review.pending == true then
			on_done(nil, "Submit the pending review first")
			return nil
		end
		local requests = request_scope.new()
		requests.run(function(done)
			return service.request("POST", base .. "/reviews", {
				body = pending and "Pending review" or nil,
				event = pending and "PENDING" or "COMMENT",
				commit_id = commit_id,
				comments = { raw_comment },
			}, done, { action = "Create review comment", repo = pr.repo_full_name, pr_id = pr.id })
		end, function(raw_review, err)
			if err then
				on_done(nil, err)
				return
			end
			local review_id = tostring(raw_review.id)
			if pending and target_review then
				target_review.id = review_id
				target_review.commit_hash = tostring(raw_review.commit_id)
				target_review.pending = true
			end
			requests.run(function(done)
				return service.request(
					"GET",
					string.format("%s/reviews/%s/comments", base, review_id),
					nil,
					done,
					{ action = "Fetch review comments", repo = pr.repo_full_name, pr_id = pr.id, review_id = review_id }
				)
			end, function(raw, fetch_err)
				if fetch_err then
					on_done(nil, fetch_err)
					return
				end
				local newest, newest_id
				for _, value in ipairs(raw) do
					local id = tonumber(value.id)
					if not newest_id or id > newest_id then
						newest = value
						newest_id = id
					end
				end
				on_done(mapper.to_comment(newest, pr, raw_review), nil)
			end)
		end)
		return requests
	end

	---@param pr PullRequest
	---@param review PullsReview|nil
	---@param event "COMMENT"|"APPROVED"|"REQUEST_CHANGES"
	---@param body string
	---@param on_done fun(ok: boolean, err: string|nil)
	---@return { cancel: fun() }|nil
	local function submit(pr, review, event, body, on_done)
		local base = endpoint(pr)
		if event == "REQUEST_CHANGES" and vim.trim(body) == "" then
			on_done(false, "Request changes body cannot be empty")
			return nil
		end
		local payload = {
			body = body,
			event = event,
			commit_id = pr.source.commit_hash,
		}
		if payload.commit_id == "" then
			payload.commit_id = nil
		end
		local review_id = review and tostring(review.id or "") or ""
		local target = review_id:match("^%d+$") and (base .. "/reviews/" .. review_id) or (base .. "/reviews")
		if target ~= base .. "/reviews" then
			payload.commit_id = nil
		end
		return service.request("POST", target, payload, function(_, err)
			on_done(err == nil, err)
		end, { action = "Submit review", repo = pr.repo_full_name, pr_id = pr.id })
	end

	---@param pr PullRequest
	---@param review PullsReview|nil
	---@param body string
	---@param on_done fun(ok: boolean, err: string|nil)
	function M.submit_review(pr, review, body, on_done)
		return submit(pr, review, "COMMENT", body, on_done)
	end

	---@param pr PullRequest
	---@param review PullsReview|nil
	---@param body string
	---@param on_done fun(ok: boolean, err: string|nil)
	function M.approve(pr, review, body, on_done)
		return submit(pr, review, "APPROVED", body, on_done)
	end

	---@param pr PullRequest
	---@param review PullsReview|nil
	---@param body string
	---@param on_done fun(ok: boolean, err: string|nil)
	function M.request_changes(pr, review, body, on_done)
		return submit(pr, review, "REQUEST_CHANGES", body, on_done)
	end

	---@param pr PullRequest
	---@param on_done fun(comments: PullsComment[]|nil, err: string|nil, reviews: table[]|nil)
	---@return { cancel: fun() }|nil
	local function fetch_comments(pr, on_done)
		local base = endpoint(pr)
		local requests = request_scope.new()
		requests.run(function(done)
			return service.fetch_all(base .. "/reviews", nil, nil, done, {
				action = string.format("Fetch %s#%s reviews", pr.repo_full_name, pr.id),
				repo = pr.repo_full_name,
				pr_id = pr.id,
			})
		end, function(reviews, err)
			if err then
				on_done(nil, err)
				return
			end

			local starts = {}
			for _, review in ipairs(reviews) do
				local review_id = tonumber(review.id)
				if review_id and (tonumber(review.comments_count) or 0) > 0 then
					local target = string.format("%s/reviews/%s/comments", base, review_id)
					starts[tostring(review_id)] = function(done)
						return service.request("GET", target, nil, done, {
							action = string.format(
								"Fetch %s#%s review %s comments",
								pr.repo_full_name,
								pr.id,
								review_id
							),
							repo = pr.repo_full_name,
							pr_id = pr.id,
							review_id = review_id,
						})
					end
				end
			end

			-- TODO: How the fuck do we get all Gitea review comments without one
			-- request per comment-bearing review? There is no bulk endpoint.
			requests.all(starts, function(values, errors)
				local comments = {}
				local fetched = false
				local first_error
				for _, review in ipairs(reviews) do
					local key = tostring(review.id)
					if starts[key] then
						local raw = values[key]
						if raw then
							fetched = true
							table.sort(raw, function(a, b)
								local a_created = tostring(a.created_at or "")
								local b_created = tostring(b.created_at or "")
								if a_created ~= b_created then
									return a_created < b_created
								end
								return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
							end)
							-- Gitea and Forgejo drop the reply parent ID, so stitch comments on the same review position back into a thread.
							local roots = {}
							for _, value in ipairs(raw) do
								local comment = mapper.to_comment(value, pr, review)
								local inline = comment.inline
								local side = inline and (inline.to and "RIGHT" or inline.from and "LEFT") or nil
								local line = inline and (inline.to or inline.from) or nil
								if side and line then
									local start_line = inline.start_to or inline.start_from or line
									local thread =
										table.concat({ inline.path, side, tostring(start_line), tostring(line) }, "\0")
									comment.parent_id = roots[thread]
									roots[thread] = roots[thread] or comment.id
								end
								table.insert(comments, comment)
							end
						elseif not first_error then
							first_error = errors[key]
						end
					end
				end
				if next(starts) and not fetched and first_error then
					on_done(nil, first_error, reviews)
					return
				end
				on_done(comments, nil, reviews)
			end)
		end)
		return requests
	end

	---@param pr PullRequest
	---@param _opts { force_refresh: boolean|nil }|nil
	---@param on_done fun(data: PullsReviewData|nil, err: string|nil)
	---@return { cancel: fun() }|nil
	function M.fetch(pr, _opts, on_done)
		return fetch_comments(pr, function(comments, err, raw_reviews)
			if err then
				on_done(nil, err)
				return
			end
			local pending, pending_id
			for _, raw in ipairs(raw_reviews) do
				local id = tonumber(raw.id)
				if tostring(raw.state or ""):upper() == "PENDING" and id and (not pending_id or id > pending_id) then
					pending = raw
					pending_id = id
				end
			end
			local commit_hash = tostring((pending and pending.commit_id) or pr.source.commit_hash)
			local metadata = mapper.to_review_data(pr, raw_reviews)
			on_done({
				review = {
					id = pending and tostring(pending.id) or nil,
					commit_hash = commit_hash ~= "" and commit_hash or nil,
					pending = pending ~= nil,
				},
				comments = comments,
				tasks = {},
				reviewers = metadata.reviewers,
				history = metadata.history,
			}, nil)
		end)
	end

	---@param pr PullRequest
	---@param review PullsReview
	---@param on_done fun(ok: boolean, err: string|nil)
	---@return { cancel: fun() }|nil
	function M.start_review(pr, review, on_done)
		local commit_id = pr.source.commit_hash
		if commit_id == "" then
			on_done(false, "Invalid " .. service.name .. " review")
			return nil
		end
		if review.pending == true and tostring(review.id or ""):match("^%d+$") then
			on_done(true, nil)
			return nil
		end
		return service.request("POST", endpoint(pr) .. "/reviews", {
			body = "Pending review",
			event = "PENDING",
			commit_id = commit_id,
		}, function(raw, err)
			if err then
				on_done(false, err)
				return
			end
			local id = tostring(raw.id)
			review.id = id
			review.commit_hash = tostring(raw.commit_id)
			review.pending = true
			on_done(true, nil)
		end, { action = "Start review", repo = pr.repo_full_name, pr_id = pr.id })
	end

	---@param pr PullRequest
	---@param review PullsReview
	---@param on_done fun(ok: boolean, err: string|nil)
	function M.discard_review(pr, review, on_done)
		if review.pending ~= true then
			on_done(false, "No pending " .. service.name .. " review")
			return nil
		end
		return service.request("DELETE", string.format("%s/reviews/%s", endpoint(pr), review.id), nil, function(_, err)
			on_done(err == nil, err)
		end, { action = "Discard review", repo = pr.repo_full_name, pr_id = pr.id, review_id = review.id })
	end

	---@param pr PullRequest
	---@param content string
	---@param inline PullsInlineCommentPosition
	---@param opts PullsAddCommentOpts|nil
	---@param on_done fun(comment: PullsComment|nil, err: string|nil)
	---@return { cancel: fun() }|nil
	function M.add(pr, content, inline, opts, on_done)
		local context, err = comment_context(pr, inline)
		if not context then
			on_done(nil, err)
			return nil
		end

		local comment = { body = content, path = context.path }
		local line = context.new_line or context.old_line
		if context.start_line and context.start_line ~= line and service.id ~= "gitea" then
			comment.extra_lines_count = math.abs(line - context.start_line)
		end
		local position = comment.extra_lines_count and context.start_line or line
		if context.new_line then
			comment.new_position = position
		else
			comment.old_position = position
		end

		local pending = opts and opts.pending == true or false
		local pending_review = opts and opts.review or nil
		local review_id = pending and pending_review and tostring(pending_review.id or "") or ""
		if service.id == "gitea" or not review_id:match("^%d+$") then
			return create_comment(pr, comment, context.commit_id, opts, on_done)
		end

		return service.request(
			"POST",
			string.format("%s/reviews/%s/comments", endpoint(pr), review_id),
			comment,
			function(raw, request_err)
				if request_err then
					on_done(nil, request_err)
					return
				end
				on_done(mapper.to_comment(raw, pr, { id = review_id, state = "PENDING" }), nil)
			end,
			{ action = "Add review comment", repo = pr.repo_full_name, pr_id = pr.id, review_id = review_id }
		)
	end

	return M
end

return { new = new }
