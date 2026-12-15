---@class GitLabIssue : Issue
---@field project_path string
---@field iid integer
---@field confidential boolean|nil
---@field node_id string|nil

local gitlab_mapper = require("atlas.providers.gitlab.mapper")
local config = require("atlas.config")
local detail_ui = require("atlas.issues.providers.gitlab.ui.detail")
local git = require("atlas.core.git")
local issues_api = require("atlas.issues.providers.gitlab.api.issues")
local notes_api = require("atlas.issues.providers.gitlab.api.notes")
local repository_ui = require("atlas.providers.gitlab.ui.repository")
local request_scope = require("atlas.core.requests")
local gitlab_query = require("atlas.providers.gitlab.query")

---@return AtlasGitLabIssuesViewConfig[]
local function views()
	local cfg = config.domain_options("gitlab", "issues") or {}
	local configured = cfg.views
	if not configured or #configured == 0 then
		configured = {
			{ name = "Assigned", key = "1", scope = "assigned_to_me", state = "opened" },
			{ name = "Created", key = "2", scope = "created_by_me", state = "opened" },
		}
	end
	return vim.tbl_map(function(view)
		return vim.tbl_extend("force", {}, view)
	end, configured)
end

---@param view AtlasGitLabIssuesViewConfig
---@param on_done fun(view: AtlasGitLabIssuesViewConfig)
---@return { cancel: fun() }|nil
local function resolve_view(view, on_done)
	if not view.current_repo then
		on_done(view)
		return nil
	end
	return git.local_repository(vim.fn.getcwd(), function(target)
		local resolved = vim.tbl_extend("force", {}, view)
		local repo = target and target.provider == "gitlab" and target.repo_full_name or nil
		if repo then
			resolved.project = repo
			resolved.scope = view.scope or "all"
		end
		on_done(resolved)
	end)
end

---@param view AtlasGitLabIssuesViewConfig
---@param opts IssuesFetchOpts
---@param on_done fun(page: IssuesPage, err: string|nil)
---@return { cancel: fun() }
local function fetch_issues(view, opts, on_done)
	local requests = request_scope.new()
	requests.run(function(done)
		return resolve_view(view, done)
	end, function(resolved)
		requests.run(function(done)
			return issues_api.list_issues(resolved, opts, done)
		end, function(page, err)
			page.query = gitlab_query.issue_query(resolved)
			on_done(page, err)
		end)
	end)
	return requests
end

---@param target AtlasTarget
---@return IssueRef|nil
local function issue_ref(target)
	if target.repo_full_name and target.id then
		return { key = string.format("%s#%s", target.repo_full_name, target.id) }
	end
end

---@param opts { repository?: string, query?: string }
---@return AtlasGitLabIssuesViewConfig
local function search_view(opts)
	local query = vim.trim(opts.query or "")
	return {
		name = "Search",
		layout = "compact",
		project = opts.repository,
		scope = "all",
		state = query ~= "" and "all" or "opened",
		search = query ~= "" and query or nil,
		order_by = "created_at",
		sort = "desc",
	}
end

return {
	views = views,
	issue_ref = issue_ref,
	search_view = search_view,
	capabilities = {
		actions = require("atlas.issues.providers.gitlab.actions.registry"),
		core = {
			fetch_issues = fetch_issues,
			fetch_by_refs = issues_api.fetch_by_refs,
			fetch_issue = issues_api.fetch_issue,
		},
		comments = {
			-- fetch_activity = nil,
			fetch_conversation = notes_api.fetch_conversation,
			add_comment = notes_api.add_comment,
			edit_comment = notes_api.edit_comment,
			delete_comment = notes_api.delete_comment,
			reactions = {
				options = gitlab_mapper.reactions,
				add = notes_api.add_reaction,
				remove = notes_api.remove_reaction,
			},
		},
		ui = {
			detail = detail_ui,
			repository = repository_ui,
		},
	},
}
