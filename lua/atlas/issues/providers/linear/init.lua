---@class LinearTeam
---@field id string
---@field key string
---@field name string

---@class LinearState
---@field id string
---@field name string
---@field type string
---@field color string
---@field position number|nil

---@class LinearProject
---@field id string
---@field name string

---@class LinearCycle
---@field id string
---@field name string|nil
---@field number number

---@class LinearLabel : IssueLabel
---@field id string

---@class LinearIssue : Issue
---@field id string|nil
---@field priority string|nil
---@field priority_value number|nil
---@field team LinearTeam|nil
---@field project LinearProject|nil
---@field cycle LinearCycle|nil

---@class LinearIssueDetails : IssueDetails
---@field id string|nil
---@field key string|nil
---@field team LinearTeam|nil
---@field state LinearState|nil
---@field parent IssueRef|nil
---@field story_points number|nil
---@field duedate string|nil
---@field priority string|nil
---@field priority_value number|nil
---@field project LinearProject|nil
---@field cycle LinearCycle|nil
---@field labels LinearLabel[]

---@class LinearIssueComment : IssueComment
---@field reaction_ids table<string, string>|nil The viewer's reaction id per Linear emoji

local config = require("atlas.config")
local request_scope = require("atlas.core.requests")
local issues_api = require("atlas.issues.providers.linear.api.issues")
local comments_api = require("atlas.issues.providers.linear.api.comments")
local history_api = require("atlas.issues.providers.linear.api.history")

---@return AtlasLinearIssuesViewConfig[]
local function views()
	local configured = (config.domain_options("linear", "issues") or {}).views
	if not configured or #configured == 0 then
		configured = {
			{
				name = "Assigned",
				key = "1",
				layout = "compact",
				filter = {
					assignee = { isMe = { eq = true } },
					state = { type = { ["in"] = { "triage", "backlog", "unstarted", "started" } } },
				},
			},
		}
	end
	return vim.deepcopy(configured)
end

---@param view AtlasLinearIssuesViewConfig
---@param opts IssuesFetchOpts
---@param on_done fun(page: IssuesPage, err: string|nil)
---@return AtlasRequestScope
local function fetch_issues(view, opts, on_done)
	local requests = request_scope.new()
	requests.run(function(done)
		return issues_api.list_issues(view, opts, done)
	end, function(page, err)
		local scope = {
			search = view.search,
			filter = view.filter,
			order_by = view.order_by,
			include_archived = view.include_archived,
		}
		local ok, query = pcall(vim.json.encode, scope)
		page.query = next(scope) and (ok and query or "Invalid Linear filters") or "All issues"
		on_done(page, err)
	end)
	return requests
end

---@param target AtlasTarget
---@return IssueRef|nil
local function issue_ref(target)
	if target.id then
		return { key = tostring(target.id) }
	end
end

---@param opts { repository?: string, query?: string }
---@return AtlasLinearIssuesViewConfig
local function search_view(opts)
	local query = vim.trim(opts.query or "")
	return {
		name = "Search",
		layout = "compact",
		-- `repository` is a team key, like the Jira project key.
		filter = opts.repository and { team = { key = { eq = opts.repository } } } or nil,
		search = query ~= "" and query or nil,
	}
end

return {
	views = views,
	issue_ref = issue_ref,
	search_view = search_view,
	capabilities = {
		actions = require("atlas.issues.providers.linear.actions.registry"),
		core = {
			fetch_issues = fetch_issues,
			fetch_by_refs = issues_api.fetch_by_refs,
			fetch_issue = issues_api.fetch_issue,
		},
		comments = {
			fetch_activity = history_api.fetch,
			fetch_conversation = comments_api.fetch_conversation,
			add_comment = comments_api.add_comment,
			edit_comment = comments_api.edit_comment,
			delete_comment = comments_api.delete_comment,
			reactions = {
				options = comments_api.reactions,
				add = comments_api.add_reaction,
				remove = comments_api.remove_reaction,
			},
		},
		ui = {
			detail = require("atlas.issues.providers.linear.ui.detail"),
		},
	},
}
