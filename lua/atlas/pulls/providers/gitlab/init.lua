---@class GitLabPullRequestDiffRefs
---@field base_sha string|nil
---@field head_sha string|nil
---@field start_sha string|nil

---@class GitLabPullRequest : PullRequest
---@field merge_status string|nil
---@field detailed_merge_status string|nil
---@field pipeline_status string|nil
---@field diff_refs GitLabPullRequestDiffRefs|nil
---@field node_id string|nil

---@class GitLabPullsLabel : PullsLabel
---@field text_color string|nil

---@class GitLabPullRequestDetails : PullRequestDetails
---@field assignees AtlasUser[]
---@field labels GitLabPullsLabel[]

---@class GitLabPullsActivityEntry : PullsActivityEntry
---@field inline_thread boolean|nil

local activity_api = require("atlas.pulls.providers.gitlab.api.activity")
local changes_api = require("atlas.pulls.providers.gitlab.api.changes")
local checks_api = require("atlas.pulls.providers.gitlab.api.checks")
local comments_api = require("atlas.pulls.providers.gitlab.api.comments")
local config = require("atlas.config")
local detail_ui = require("atlas.pulls.providers.gitlab.ui.detail")
local git = require("atlas.core.git")
local metadata_api = require("atlas.issues.providers.gitlab.api.metadata")
local pullrequests_api = require("atlas.pulls.providers.gitlab.api.pullrequests")
local reviews_api = require("atlas.pulls.providers.gitlab.api.reviews")
local repository_ui = require("atlas.providers.gitlab.ui.repository")
local gitlab_query = require("atlas.providers.gitlab.query")
local request_scope = require("atlas.core.requests")
local users_api = require("atlas.providers.gitlab.users")
local gitlab_mapper = require("atlas.providers.gitlab.mapper")

---@return AtlasGitLabPullsViewConfig[]
local function views()
	local options = config.domain_options("gitlab", "pulls") or {}
	local configured = options.views
	if not configured or #configured == 0 then
		configured = {
			{ name = "Assigned", key = "1", scope = "assigned_to_me" },
			{ name = "Created", key = "2", scope = "created_by_me" },
		}
	end
	return vim.tbl_map(function(view)
		return vim.tbl_extend("force", {}, view)
	end, configured)
end

---@param view AtlasGitLabPullsViewConfig
---@param on_done fun(view: AtlasGitLabPullsViewConfig)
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

---@param view AtlasGitLabPullsViewConfig
---@param opts PullsFetchOpts
---@param on_done fun(page: PullsPage, err: string[]|nil)
---@return AtlasRequestScope
local function fetch_pullrequests(view, opts, on_done)
	local requests = request_scope.new()
	requests.run(function(done)
		return resolve_view(view, done)
	end, function(resolved)
		local query = gitlab_query.query(resolved)
		requests.run(function(done)
			return pullrequests_api.fetch_states(resolved, gitlab_query.api_states(resolved), opts, done)
		end, function(page, err)
			page.query = query
			on_done(page, err)
		end)
	end)
	return requests
end

---@param opts { repository?: string, query?: string, branch?: string }
---@return AtlasGitLabPullsViewConfig
local function search_view(opts)
	local query = vim.trim(opts.query or "")
	return {
		name = "Search",
		layout = "compact",
		project = opts.repository,
		scope = "all",
		source_branch = opts.branch,
		search = query ~= "" and query or nil,
		_states = query ~= "" and { "open", "merged", "declined" } or nil,
	}
end

return {
	views = views,
	search_view = search_view,
	resolve_search = gitlab_query.query,
	capabilities = {
		actions = require("atlas.pulls.providers.gitlab.actions.registry"),
		core = {
			fetch_pullrequests = fetch_pullrequests,
			fetch_by_refs = pullrequests_api.fetch_by_refs,
			fetch_commit_pull = pullrequests_api.fetch_commit_pull,
			fetch_pullrequest = pullrequests_api.fetch_pullrequest,
			fetch_reviewers = reviews_api.fetch_reviewers,
			merge = pullrequests_api.merge,
			decline = pullrequests_api.decline,
			fetch_merge_checks = checks_api.fetch,
			fetch_diffstat = changes_api.fetch_diffstat,
			fetch_commits = changes_api.fetch_commits,
			fetch_merge_message = changes_api.fetch_merge_message,
		},
		write = {
			create = pullrequests_api.create_pr,
			update = pullrequests_api.update_pr,
			fetch_reviewer_candidates = pullrequests_api.fetch_reviewer_candidates,
			fetch_labels = metadata_api.list_labels,
			fetch_assignees = function(repo_slug, on_done)
				return users_api.list_members(repo_slug, nil, on_done)
			end,
		},
		comments = {
			fetch_conversation = activity_api.fetch_conversation,
			add_comment = comments_api.add_comment,
			edit_comment = comments_api.edit_comment,
			delete_comment = comments_api.delete_comment,
			reactions = {
				options = gitlab_mapper.reactions,
				add = comments_api.add_reaction,
				remove = comments_api.remove_reaction,
			},
			set_thread_resolved = comments_api.set_thread_resolved,
		},
		reviews = {
			fetch = reviews_api.fetch,
			fetch_threads = reviews_api.fetch_threads,
			-- fetch_review_context = nil,
			-- edit_review = nil,
			-- start_review = nil,
			submit_review = reviews_api.submit,
			approve = reviews_api.approve,
			request_changes = reviews_api.request_changes,
			discard_review = reviews_api.discard,
			-- set_files_reviewed = nil,
		},
		-- tasks = {
		-- 	add_task = nil,
		-- 	edit_task = nil,
		-- 	delete_task = nil,
		-- },
		pipelines = require("atlas.pulls.pipelines.gitlab"),
		ui = {
			detail = detail_ui,
			repository = repository_ui,
		},
	},
}
