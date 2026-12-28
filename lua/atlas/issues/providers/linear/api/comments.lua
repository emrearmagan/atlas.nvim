-- https://linear.app/developers/graphql

local M = {}

local json = require("atlas.core.json")
local requests = require("atlas.core.requests")
local service = require("atlas.providers.linear.client")
local mapper = require("atlas.issues.providers.linear.api.mapper")

local REACTION_FIELDS = "reactions { id emoji user { id name displayName isMe } }"

local COMMENT_FIELDS = [[
  id body url createdAt
  parent { id }
  user { id name displayName }
  botActor { id name userDisplayName }
]] .. REACTION_FIELDS

local CONVERSATION_QUERY = string.format(
	[[
query AtlasLinearConversation($id: String!, $after: String) {
  issue(id: $id) {
    id url description createdAt
    creator { id name displayName }
    %s
    comments(first: 100, after: $after) {
      nodes { %s }
      pageInfo { hasNextPage endCursor }
    }
  }
}
]],
	REACTION_FIELDS,
	COMMENT_FIELDS
)

local CREATE_COMMENT_MUTATION = string.format(
	[[
mutation AtlasLinearCreateComment($input: CommentCreateInput!) {
  commentCreate(input: $input) { comment { %s } }
}
]],
	COMMENT_FIELDS
)

local UPDATE_COMMENT_MUTATION = string.format(
	[[
mutation AtlasLinearUpdateComment($id: String!, $input: CommentUpdateInput!) {
  commentUpdate(id: $id, input: $input) { comment { %s } }
}
]],
	COMMENT_FIELDS
)

local DELETE_COMMENT_MUTATION = [[
mutation AtlasLinearDeleteComment($id: String!) {
  commentDelete(id: $id) { success }
}
]]

local ADD_REACTION_MUTATION = [[
mutation AtlasLinearAddReaction($input: ReactionCreateInput!) {
  reactionCreate(input: $input) { reaction { id } }
}
]]

local REMOVE_REACTION_MUTATION = [[
mutation AtlasLinearRemoveReaction($id: String!) {
  reactionDelete(id: $id) { success }
}
]]

---@param issue Issue
---@param opts { force_refresh?: boolean }|nil
---@param on_done fun(conversation: IssueConversation|nil, err: string|nil)
---@return AtlasRequestScope|nil
function M.fetch_conversation(issue, opts, on_done)
	opts = opts or {}
	local cache_key = "linear:comments:" .. issue.key
	if not opts.force_refresh then
		local cached, found = service.get_cache(cache_key)
		if found then
			on_done(cached, nil)
			return nil
		end
	end

	local scope = requests.new()
	local conversation = { comments = {}, activities = {} }
	local function fetch_page(after)
		scope.run(function(done)
			return service.graphql(CONVERSATION_QUERY, { id = issue.key, after = after }, done, {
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
			service.set_cache(cache_key, conversation)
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
	return service.graphql(query, variables, function(data, err)
		if err then
			on_done(nil, err)
			return
		end
		local comment = mapper.to_comment(json.safe_table(json.safe_table(data)[field]).comment, issue.reporter)
		if not comment then
			on_done(nil, "Linear did not return the comment")
			return
		end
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
	return mutate_comment(issue, CREATE_COMMENT_MUTATION, { input = input }, "commentCreate", {
		action = parent and "Reply to comment" or "Add comment",
	}, on_done)
end

---@param issue Issue
---@param comment IssueComment
---@param body string
---@param on_done fun(comment: IssueComment|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.edit_comment(issue, comment, body, on_done)
	return mutate_comment(
		issue,
		UPDATE_COMMENT_MUTATION,
		{ id = comment.id, input = { body = body } },
		"commentUpdate",
		{ action = "Edit comment", comment_id = comment.id },
		on_done
	)
end

---@param issue Issue
---@param comment IssueComment
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.delete_comment(issue, comment, on_done)
	return service.graphql(DELETE_COMMENT_MUTATION, { id = comment.id }, function(_, err)
		if err then
			on_done(false, err)
			return
		end
		on_done(true, nil)
	end, { action = "Delete comment", issue_key = issue.key, comment_id = comment.id })
end

---@param issue Issue
---@param comment IssueComment
---@param emoji string
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.add_reaction(issue, comment, emoji, on_done)
	---@cast issue LinearIssue
	---@cast comment LinearIssueComment
	-- The description stands for the issue itself, so its reactions go on the issue.
	local target = comment.id == issue.id and "issueId" or "commentId"
	local input = { emoji = emoji, [target] = comment.id }
	return service.graphql(ADD_REACTION_MUTATION, { input = input }, function(data, err)
		if err then
			on_done(false, err)
			return
		end
		local reaction = json.safe_table(json.safe_table(json.safe_table(data).reactionCreate).reaction)
		local id = json.safe_str(reaction.id)
		if not id then
			on_done(false, "Linear did not return the reaction")
			return
		end
		comment.reaction_ids = comment.reaction_ids or {}
		comment.reaction_ids[emoji] = id
		on_done(true, nil)
	end, { action = "Add reaction", issue_key = issue.key, comment_id = comment.id })
end

---@param issue Issue
---@param comment IssueComment
---@param emoji string
---@param on_done fun(ok: boolean, err: string|nil)
---@return { cancel: fun() }|nil
function M.remove_reaction(issue, comment, emoji, on_done)
	---@cast comment LinearIssueComment
	local id = (comment.reaction_ids or {})[emoji]
	if not id then
		on_done(false, "Your Linear reaction was not found; refresh and try again")
		return nil
	end
	return service.graphql(REMOVE_REACTION_MUTATION, { id = id }, function(_, err)
		if err then
			on_done(false, err)
			return
		end
		comment.reaction_ids[emoji] = nil
		on_done(true, nil)
	end, { action = "Remove reaction", issue_key = issue.key, comment_id = comment.id })
end

return M
