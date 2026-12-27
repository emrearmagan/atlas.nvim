local mapper = require("atlas.issues.providers.forge.api.mapper")

local M = {}

---@param service ForgeService
function M.new(service)
	local api = {}

	---@param issue GiteaIssue|ForgejoIssue
	---@return string
	local function endpoint(issue)
		local owner, repo = issue.repo_full_name:match("^([^/]+)/([^/]+)$")
		return string.format("/repos/%s/%s", service.url_encode(owner), service.url_encode(repo))
	end

	---@param issue GiteaIssue|ForgejoIssue
	---@param body string
	---@param _opts { parent?: IssueComment }|nil
	---@param on_done fun(comment: IssueComment|nil, err: string|nil)
	function api.add(issue, body, _opts, on_done)
		if vim.trim(body) == "" then
			on_done(nil, "Comment cannot be empty")
			return nil
		end
		return service.request(
			"POST",
			string.format("%s/issues/%d/comments", endpoint(issue), issue.number),
			{ body = body },
			function(raw, err)
				if err then
					on_done(nil, err)
					return
				end
				on_done(mapper.to_comment(raw, issue), nil)
			end,
			{ action = "Add issue comment", issue_key = issue.key }
		)
	end

	---@param issue GiteaIssue|ForgejoIssue
	---@param comment_id string|integer
	---@param body string
	---@param on_done fun(comment: IssueComment|nil, err: string|nil)
	function api.edit(issue, comment_id, body, on_done)
		if vim.trim(body) == "" then
			on_done(nil, "Comment cannot be empty")
			return nil
		end
		return service.request(
			"PATCH",
			string.format("%s/issues/comments/%s", endpoint(issue), comment_id),
			{ body = body },
			function(raw, err)
				if err then
					on_done(nil, err)
					return
				end
				on_done(mapper.to_comment(raw, issue), nil)
			end,
			{ action = "Edit issue comment", issue_key = issue.key }
		)
	end

	---@param issue GiteaIssue|ForgejoIssue
	---@param comment_id string|integer
	---@param on_done fun(ok: boolean, err: string|nil)
	function api.delete(issue, comment_id, on_done)
		return service.request(
			"DELETE",
			string.format("%s/issues/comments/%s", endpoint(issue), comment_id),
			nil,
			function(_, err)
				on_done(err == nil, err)
			end,
			{ action = "Delete issue comment", issue_key = issue.key }
		)
	end

	---@param method "POST"|"DELETE"
	---@param issue GiteaIssue|ForgejoIssue
	---@param comment_id string|integer
	---@param content string
	---@param on_done fun(ok: boolean, err: string|nil)
	local function send_reaction(method, issue, comment_id, content, on_done)
		local target = comment_id == "description"
				and string.format("%s/issues/%d/reactions", endpoint(issue), issue.number)
			or string.format("%s/issues/comments/%s/reactions", endpoint(issue), comment_id)
		return service.request(
			method,
			target,
			{ content = content },
			function(_, err)
				on_done(err == nil, err)
			end,
			{ action = method == "POST" and "Add comment reaction" or "Remove comment reaction", issue_key = issue.key }
		)
	end

	---@param issue GiteaIssue|ForgejoIssue
	---@param comment_id string|integer
	---@param content string
	---@param on_done fun(ok: boolean, err: string|nil)
	function api.add_reaction(issue, comment_id, content, on_done)
		return send_reaction("POST", issue, comment_id, content, on_done)
	end

	---@param issue GiteaIssue|ForgejoIssue
	---@param comment_id string|integer
	---@param content string
	---@param on_done fun(ok: boolean, err: string|nil)
	function api.remove_reaction(issue, comment_id, content, on_done)
		return send_reaction("DELETE", issue, comment_id, content, on_done)
	end

	return api
end

return M
