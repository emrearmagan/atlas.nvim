local request_scope = require("atlas.core.requests")
local suggestions = require("atlas.pulls.diff.suggestions")
local utils = require("atlas.mcp.tools.utils")

local REF = {
	type = "string",
	minLength = 1,
	description = "Pull request URL, or a reference like #12 or owner/repo#12 in the repository in the current directory.",
}

---@param pr PullRequest
---@return table
local function summary(pr)
	return {
		provider = pr.provider,
		repository = pr.repo_full_name,
		id = pr.id,
		title = pr.title,
		state = pr.state,
		author = utils.user(pr.author),
		source = pr.source and pr.source.branch,
		destination = pr.destination and pr.destination.branch,
		url = pr.link and pr.link.html,
		updated_at = pr.updated_on,
	}
end

---@param comment PullsComment
---@return table
local function format_comment(comment)
	local inline = comment.inline
	local file = inline or comment.file
	return {
		id = comment.id,
		parent_id = comment.parent_id,
		author = utils.user(comment.author),
		body = comment.body,
		created_at = comment.created_at,
		path = file and file.path,
		start_line = inline and (inline.to and inline.start_to or inline.start_from),
		line = inline and (inline.to or inline.from),
		state = comment.state,
		pending = comment.pending,
		url = comment.url,
	}
end

---@param review PullsReviewHistoryEntry
---@return table
local function format_review(review)
	return {
		author = utils.user(review.author),
		state = review.state,
		body = review.body,
		submitted_at = review.submitted_on,
	}
end

---@param ... PullsComment[]|nil
---@return table[]
local function comments(...)
	local seen, result = {}, {}
	for _, list in ipairs({ ... }) do
		for _, comment in ipairs(list or {}) do
			local id = tostring(comment.id)
			if not seen[id] and not comment.deleted then
				seen[id] = true
				table.insert(result, format_comment(comment))
			end
		end
	end
	table.sort(result, function(left, right)
		return (left.created_at or "") < (right.created_at or "")
	end)
	return result
end

---@param pr PullRequest
---@param capabilities PullsProviderCapabilities
---@param on_done fun(result: table)
local function read(pr, capabilities, on_done)
	local opts = { force_refresh = true }
	local starts = {
		details = function(done)
			return capabilities.core.fetch_pullrequest(pr, opts, done)
		end,
	}
	if capabilities.comments and capabilities.comments.fetch_conversation then
		starts.conversation = function(done)
			return capabilities.comments.fetch_conversation(pr, opts, done)
		end
	end
	if capabilities.reviews then
		starts.threads = function(done)
			return capabilities.reviews.fetch_threads(pr, opts, done)
		end
	end

	request_scope.new().all(starts, function(values, errors)
		local details = values.details or {}
		local conversation = values.conversation or {}
		local result = summary(pr)
		result.head = pr.source and pr.source.commit_hash
		result.description = details.description
		result.labels = details.labels and vim.tbl_map(function(label)
			return label.name
		end, details.labels)
		result.assignees = details.assignees and vim.tbl_map(utils.user, details.assignees)
		result.reviews = conversation.reviews and vim.tbl_map(format_review, conversation.reviews)
		result.comments = comments(conversation.comments, (values.threads or {}).comments)
		result.errors = not vim.tbl_isempty(errors) and errors or nil
		on_done(result)
	end)
end

---@param pr PullRequest
---@param args { file?: string, start_line?: integer, end_line?: integer }
---@return PullsInlineCommentPosition|nil
local function inline_position(pr, args)
	local first = args.start_line
	if not args.file or not first then
		return nil
	end
	local last = args.end_line or first
	return {
		path = args.file,
		to = last,
		start_to = first ~= last and first or nil,
		commit_hash = pr.source.commit_hash,
	}
end

---@param list PullsComment[]
---@param id any
---@return PullsComment|nil
local function find_comment(list, id)
	for _, comment in ipairs(list) do
		if tostring(comment.id) == tostring(id) then
			return comment
		end
	end
end

---@type AtlasMcpTool[]
return {
	{
		name = "atlas_pulls_search",
		description = "Find pull requests on the user's GitHub, GitLab, Bitbucket, Azure DevOps, Gitea, and Forgejo.",
		annotations = { readOnlyHint = true },
		inputSchema = {
			type = "object",
			properties = {
				query = utils.QUERY,
				repository = {
					type = "string",
					description = 'Only search this repository: owner/repo, a repository URL, or "." for the repository in the current directory.',
				},
				provider = utils.provider("pulls"),
			},
		},
		call = function(args, context, on_done)
			utils.search("pulls", args, context, function(provider, search, done)
				---@cast provider PullsProvider
				local view = provider.search_view(search)
				local opts = { force_refresh = true, pagelen = 20 }
				return provider.capabilities.core.fetch_pullrequests(view, opts, function(page, errors)
					done(vim.tbl_map(summary, page and page.items or {}), errors and table.concat(errors, "; ") or nil)
				end)
			end, on_done)
		end,
	},
	{
		name = "atlas_pulls_get",
		description = "Read one pull request with its description, comments, and reviews.",
		annotations = { readOnlyHint = true },
		inputSchema = {
			type = "object",
			properties = { ref = REF },
			required = { "ref" },
		},
		call = function(args, context, on_done)
			utils.target(args.ref, "pulls", context, function(target, provider, err)
				if not target or not provider then
					on_done(nil, err)
					return
				end
				---@cast provider PullsProvider
				local ref = { id = target.id, repo_full_name = target.repo_full_name }
				provider.capabilities.core.fetch_by_refs({ ref }, { force_refresh = true }, function(found, fetch_err)
					if not found or not found[1] then
						on_done(nil, fetch_err or (args.ref .. " not found"))
						return
					end
					read(found[1], provider.capabilities, on_done)
				end)
			end)
		end,
	},
	{
		name = "atlas_pulls_comment",
		description = "Comment on lines of a pull request, or reply to a review comment. It goes to the user's pending review, so they can check it before they submit. Not available on Azure DevOps, which has no pending comments.",
		inputSchema = {
			type = "object",
			properties = {
				ref = REF,
				file = {
					type = "string",
					minLength = 1,
					description = "Repository-relative file path. Leave it out for a reply.",
				},
				start_line = {
					type = "integer",
					minimum = 1,
					description = "First line, in the pull request's head version of the file.",
				},
				end_line = { type = "integer", minimum = 1, description = "Last line. Defaults to start_line." },
				body = { type = "string", description = "Comment text in Markdown." },
				suggestion = {
					type = "string",
					description = "Code that replaces the lines, as a suggestion the author can apply. Needs start_line.",
				},
				reply_to = { type = "string", description = "Id of a review comment from atlas_pulls_get to reply to." },
			},
			required = { "ref" },
		},
		call = function(args, context, on_done)
			if not args.reply_to and not (args.file and args.start_line) then
				on_done(nil, "Pass file and start_line, or reply_to for a reply")
				return
			end
			if args.suggestion and not args.start_line then
				on_done(nil, "A suggestion needs start_line")
				return
			end

			utils.target(args.ref, "pulls", context, function(target, provider, err)
				if not target or not provider then
					on_done(nil, err)
					return
				end
				---@cast provider PullsProvider
				local add = provider.capabilities.comments and provider.capabilities.comments.add_comment
				local reviews = provider.capabilities.reviews
				if not add or not reviews then
					on_done(nil, provider.name .. " can't add review comments")
					return
				end

				local body = vim.trim(args.body or "")
				if args.suggestion then
					local lines = vim.split(args.suggestion:gsub("\n$", ""), "\n", { plain = true })
					body = vim.trim(body .. "\n\n" .. suggestions.format(lines, target.provider))
				end
				if body == "" then
					on_done(nil, "Pass a body or a suggestion")
					return
				end

				local ref = { id = target.id, repo_full_name = target.repo_full_name }
				provider.capabilities.core.fetch_by_refs({ ref }, { force_refresh = true }, function(found, fetch_err)
					local pr = found and found[1]
					if not pr then
						on_done(nil, fetch_err or (args.ref .. " not found"))
						return
					end

					---@param parent PullsComment|nil
					local function post(parent)
						local opts = { parent = parent, inline = inline_position(pr, args), pending = true }
						add(pr, body, opts, function(created, add_err)
							if add_err then
								on_done(nil, add_err)
								return
							end
							require("atlas.pulls.diff").refresh(pr)
							on_done(created and format_comment(created) or vim.empty_dict())
						end)
					end

					if not args.reply_to then
						post(nil)
						return
					end
					-- TODO: this fetches the whole review, history etc. just for the thread id. Find something better.
					reviews.fetch(pr, { force_refresh = true }, function(data, review_err)
						local parent = data and find_comment(data.comments, args.reply_to)
						if not parent then
							on_done(nil, review_err or ("No review comment " .. tostring(args.reply_to)))
							return
						end
						post(parent)
					end)
				end)
			end)
		end,
	},
}
