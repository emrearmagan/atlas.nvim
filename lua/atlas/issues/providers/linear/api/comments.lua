-- https://linear.app/developers/graphql

local M = {}

local json = require("atlas.core.json")
local memory_cache = require("atlas.core.memory_cache")
local requests = require("atlas.core.requests")
local service = require("atlas.providers.linear.client")
local mapper = require("atlas.issues.providers.linear.api.mapper")

local COMMENT_FIELDS = [[
  id body url createdAt
  parent { id }
  user { id name displayName }
  botActor { id name userDisplayName }
]]

local CONVERSATION_QUERY = [[
query AtlasLinearConversation($id: String!, $after: String) {
  issue(id: $id) {
    id url description createdAt
    creator { id name displayName }
    comments(first: 100, after: $after) {
      nodes { %s }
      pageInfo { hasNextPage endCursor }
    }
  }
}
]]

---@param issue Issue
---@return string
local function cache_key(issue)
	return "linear:comments:" .. issue.key
end

---@param issue Issue
local function clear_cache(issue)
	memory_cache.delete(cache_key(issue))
	-- Lists and the issue itself carry comment_count.
	memory_cache.clear_prefix("linear:issue")
end

---@param issue Issue
---@param opts { force_refresh?: boolean }|nil
---@param on_done fun(conversation: IssueConversation|nil, err: string|nil)
---@return AtlasRequestScope|nil
function M.fetch_conversation(issue, opts, on_done)
	opts = opts or {}
	if not opts.force_refresh then
		local cached, found = service.get_cache(cache_key(issue))
		if found then
			on_done(cached, nil)
			return nil
		end
	end

	local scope = requests.new()
	local query = string.format(CONVERSATION_QUERY, COMMENT_FIELDS)
	local conversation = { comments = {}, activities = {} }
	local function fetch_page(after)
		scope.run(function(done)
			return service.graphql(query, { id = issue.key, after = after }, done, {
				action = "Fetch issue comments",
				issue_key = issue.key,
			})
		end, function(data, err)
			if err then
				on_done(nil, err)
				return
			end
			local raw = json.safe_table(json.safe_table(data).issue)
			local connection = json.safe_table(raw.comments)
			conversation.description = conversation.description or mapper.to_description(raw)
			for _, node in ipairs(json.safe_table(connection.nodes)) do
				local comment = mapper.to_comment(node, issue.reporter)
				if comment then
					table.insert(conversation.comments, comment)
				end
			end
			local page_info = json.safe_table(connection.pageInfo)
			local cursor = json.safe_str(page_info.endCursor)
			if page_info.hasNextPage == true and cursor then
				fetch_page(cursor)
				return
			end
			service.set_cache(cache_key(issue), conversation)
			on_done(conversation, nil)
		end)
	end
	fetch_page(nil)
	return scope
end

---@param issue Issue
---@param query string
---@param variables table
---@param field "commentCreate"|"commentUpdate"
---@param ctx table
---@param on_done fun(comment: IssueComment|nil, err: string|nil)
---@return { cancel: fun() }|nil
local function mutate_comment(issue, query, variables, field, ctx, on_done)
	return service.graphql(string.format(query, COMMENT_FIELDS), variables, function(data, err)
		if err then
			on_done(nil, err)
			return
		end
		local payload = json.safe_table(json.safe_table(data)[field])
		local comment = mapper.to_comment(payload.comment, issue.reporter)
		if payload.success ~= true or not comment then
			on_done(nil, "Failed to save Linear comment")
			return
		end
		clear_cache(issue)
		on_done(comment, nil)
	end, vim.tbl_extend("force", { issue_key = issue.key }, ctx))
end

---@param issue Issue
---@param body string
---@param opts { parent?: IssueComment }|nil
---@param on_done fun(comment: IssueComment|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.add_comment(issue, body, opts, on_done)
	local parent = opts and opts.parent
	local input = {
		-- Linear accepts the identifier ("ROB-1") as issueId.
		issueId = issue.key,
		body = body,
		-- Linear rejects a reply whose parent is itself a reply, so point at the thread root.
		parentId = parent and (parent.thread_id or parent.id),
	}
	return mutate_comment(
		issue,
		[[mutation AtlasLinearCreateComment($input: CommentCreateInput!) {
  commentCreate(input: $input) { success comment { %s } }
}]],
		{ input = input },
		"commentCreate",
		{ action = parent and "Reply to comment" or "Add comment" },
		on_done
	)
end

---@param issue Issue
---@param comment IssueComment
---@param body string
---@param on_done fun(comment: IssueComment|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.edit_comment(issue, comment, body, on_done)
	return mutate_comment(
		issue,
		[[mutation AtlasLinearUpdateComment($id: String!, $input: CommentUpdateInput!) {
  commentUpdate(id: $id, input: $input) { success comment { %s } }
}]],
		{ id = comment.id, input = { body = body } },
		"commentUpdate",
		{ action = "Edit comment", comment_id = comment.id },
		function(updated, err)
			if updated then
				updated.reactions = comment.reactions
			end
			on_done(updated, err)
		end
	)
end

---@param issue Issue
---@param comment IssueComment
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.delete_comment(issue, comment, on_done)
	return service.graphql(
		"mutation AtlasLinearDeleteComment($id: String!) { commentDelete(id: $id) { success } }",
		{ id = comment.id },
		function(data, err)
			if err then
				on_done(false, err)
				return
			end
			if json.safe_table(json.safe_table(data).commentDelete).success ~= true then
				on_done(false, "Failed to delete Linear comment")
				return
			end
			clear_cache(issue)
			on_done(true, nil)
		end,
		{ action = "Delete comment", issue_key = issue.key, comment_id = comment.id }
	)
end

return M
