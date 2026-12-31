local request_scope = require("atlas.core.requests")
local utils = require("atlas.mcp.tools.utils")

---@param issue Issue
---@param provider_id AtlasProviderId
---@return table
local function summary(issue, provider_id)
	return {
		provider = provider_id,
		key = issue.key,
		title = issue.title,
		status = issue.status,
		type = issue.type and issue.type.name,
		assignee = utils.user(issue.assignee),
		reporter = utils.user(issue.reporter),
		url = issue.url,
		updated_at = issue.updated_at,
	}
end

---@param comment IssueComment
---@return table
local function format_comment(comment)
	return {
		id = comment.id,
		parent_id = comment.parent_id,
		author = utils.user(comment.author),
		body = comment.body,
		created_at = comment.created_at,
		url = comment.url,
	}
end

---@param issue Issue
---@param provider IssuesProvider
---@param on_done fun(result: table)
local function read(issue, provider, on_done)
	local capabilities = provider.capabilities
	local opts = { force_refresh = true }
	local starts = {
		details = function(done)
			return capabilities.core.fetch_issue(issue, opts, done)
		end,
	}
	if capabilities.comments and capabilities.comments.fetch_conversation then
		starts.conversation = function(done)
			return capabilities.comments.fetch_conversation(issue, opts, done)
		end
	end

	request_scope.new().all(starts, function(values, errors)
		local details = values.details or {}
		local conversation = values.conversation or {}
		local result = summary(issue, provider.id)
		result.description = details.description
		result.labels = details.labels and vim.tbl_map(function(label)
			return label.name
		end, details.labels)
		result.assignees = details.assignees and vim.tbl_map(utils.user, details.assignees)
		result.comments = vim.tbl_map(
			format_comment,
			vim.tbl_filter(function(comment)
				return not comment.deleted
			end, conversation.comments or {})
		)
		result.errors = not vim.tbl_isempty(errors) and errors or nil
		on_done(result)
	end)
end

---@type AtlasMcpTool[]
return {
	{
		name = "atlas_issues_search",
		description = "Find issues on the user's GitHub, GitLab, Azure DevOps, Gitea, Forgejo, and Jira.",
		annotations = { readOnlyHint = true },
		inputSchema = {
			type = "object",
			properties = {
				query = utils.QUERY,
				repository = {
					type = "string",
					description = 'Only search this repository: owner/repo, a repository URL, or "." for the repository in the current directory. A project key for Jira.',
				},
				provider = utils.provider("issues"),
			},
		},
		call = function(args, context, on_done)
			utils.search("issues", args, context, function(provider, search, done)
				---@cast provider IssuesProvider
				local view = provider.search_view(search)
				local opts = { force_refresh = true, pagelen = 20 }
				return provider.capabilities.core.fetch_issues(view, opts, function(page, err)
					done(
						vim.tbl_map(function(issue)
							return summary(issue, provider.id)
						end, page and page.items or {}),
						err
					)
				end)
			end, on_done)
		end,
	},
	{
		name = "atlas_issues_get",
		description = "Read one issue with its description and comments.",
		annotations = { readOnlyHint = true },
		inputSchema = {
			type = "object",
			properties = {
				ref = {
					type = "string",
					minLength = 1,
					description = "Issue URL, a Jira key, or a reference like #12 or owner/repo#12 in the repository in the current directory.",
				},
			},
			required = { "ref" },
		},
		call = function(args, context, on_done)
			utils.target(args.ref, "issues", context, function(target, provider, err)
				if not target or not provider then
					on_done(nil, err)
					return
				end

				---@cast provider IssuesProvider
				local ref = provider.issue_ref(target)
				if not ref then
					on_done(nil, "Not an issue: " .. args.ref)
					return
				end

				provider.capabilities.core.fetch_by_refs({ ref }, { force_refresh = true }, function(found, fetch_err)
					if not found or not found[1] then
						on_done(nil, fetch_err or (args.ref .. " not found"))
						return
					end
					read(found[1], provider, on_done)
				end)
			end)
		end,
	},
}
