---@class GitHubPullStackEntry
---@field position integer
---@field number integer|nil

---@class GitHubPullStack
---@field position integer
---@field size integer
---@field entries GitHubPullStackEntry[]|nil

---@class GitHubPullRequest : PullRequest
---@field node_id string
---@field head_repository string|nil
---@field review_decision string|nil
---@field check_status string|nil
---@field merge_state string|nil
---@field auto_merge_method string|nil
---@field lines_added number
---@field lines_removed number
---@field stack GitHubPullStack|nil

---@class GitHubPullRequestDetails : PullRequestDetails
---@field assignees AtlasUser[]
---@field labels PullsLabel[]
---@field stack GitHubPullStack|nil
---@field can_enable_auto_merge boolean
---@field can_disable_auto_merge boolean

local activity_api = require("atlas.pulls.providers.github.api.activity")
local changes_api = require("atlas.pulls.providers.github.api.changes")
local checks_api = require("atlas.pulls.providers.github.api.checks")
local config = require("atlas.config")
local comments_api = require("atlas.pulls.providers.github.api.comments")
local github_mapper = require("atlas.providers.github.mapper")
local git = require("atlas.core.git")
local pullrequests_api = require("atlas.pulls.providers.github.api.pullrequests")
local reviews_api = require("atlas.pulls.providers.github.api.reviews")
local request_scope = require("atlas.core.requests")
local search_query = require("atlas.providers.github.query")
local ui_detail = require("atlas.pulls.providers.github.ui.detail")
local ui_repository = require("atlas.providers.github.ui.repository")
local users_api = require("atlas.providers.github.users")

---@return AtlasGitHubViewConfig[]
local function views()
	local options = config.domain_options("github", "pulls") or {}
	---@cast options AtlasGitHubPullsConfig
	local configured = options.views
	if not configured or #configured == 0 then
		configured = { { name = "Me", key = "1", search = "involves:@me", layout = "compact" } }
	end
	return vim.tbl_map(function(view)
		return vim.tbl_extend("force", {}, view)
	end, configured)
end

---@param view AtlasGitHubViewConfig
---@param on_done fun(view: AtlasGitHubViewConfig)
---@return { cancel: fun() }|nil
local function resolve_view(view, on_done)
	if not view.current_repo then
		on_done(view)
		return nil
	end
	return git.local_repository(vim.fn.getcwd(), function(target)
		local resolved = vim.tbl_extend("force", {}, view)
		local repo = target and target.provider == "github" and target.repo_full_name or nil
		if repo then
			local additional = (view.search and view.search ~= "") and (" " .. view.search) or ""
			resolved.search = string.format("repo:%s%s", repo, additional)
		end
		on_done(resolved)
	end)
end

---@param view AtlasGitHubViewConfig
---@param opts PullsFetchOpts
---@param on_done fun(page: PullsPage, err: string[]|nil)
---@return AtlasRequestScope
local function fetch_pullrequests(view, opts, on_done)
	local requests = request_scope.new()
	requests.run(function(done)
		return resolve_view(view, done)
	end, function(resolved)
		local query = search_query.query(resolved)
		requests.run(function(done)
			return pullrequests_api.fetch_search(search_query.queries(resolved), opts, done)
		end, function(page, err)
			page.query = query
			on_done(page, err)
		end)
	end)
	return requests
end

---@param opts { repository?: string, query?: string, branch?: string }
---@return AtlasGitHubViewConfig
local function search_view(opts)
	local query = vim.trim(opts.query or "")
	local parts = { "is:pr" }
	if opts.repository then
		table.insert(parts, 1, "repo:" .. opts.repository)
	end
	if opts.branch then
		table.insert(parts, "head:" .. opts.branch)
	end
	if query ~= "" then
		table.insert(parts, query)
	end
	local all_states = query ~= "" and search_query.states(query) == nil

	return {
		name = "Search",
		layout = "compact",
		search = table.concat(parts, " "),
		_states = all_states and { "open", "merged", "declined" } or nil,
	}
end

return {
	views = views,
	search_view = search_view,
	resolve_search = search_query.query,
	capabilities = {
		actions = require("atlas.pulls.providers.github.actions.registry"),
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
			fetch_merge_message = pullrequests_api.fetch_merge_message,
		},
		write = {
			create = pullrequests_api.create_pr,
			update = pullrequests_api.update_pr,
			fetch_reviewer_candidates = pullrequests_api.fetch_reviewer_candidates,
			fetch_labels = pullrequests_api.list_labels,
			fetch_assignees = function(repo_slug, on_done)
				return users_api.get_assignable_users(repo_slug, nil, on_done)
			end,
		},
		comments = {
			fetch_conversation = activity_api.fetch_conversation,
			add_comment = comments_api.add_comment,
			edit_comment = comments_api.edit_comment,
			delete_comment = comments_api.delete_comment,
			reactions = {
				options = github_mapper.reactions,
				add = comments_api.add_reaction,
				remove = comments_api.remove_reaction,
			},
			set_thread_resolved = comments_api.set_thread_resolved,
		},
		reviews = {
			fetch = reviews_api.fetch,
			fetch_threads = reviews_api.fetch_threads,
			fetch_review_context = reviews_api.fetch_context,
			edit_review = reviews_api.edit_review,
			start_review = reviews_api.start,
			submit_review = reviews_api.submit,
			approve = reviews_api.approve,
			request_changes = reviews_api.request_changes,
			discard_review = reviews_api.discard,
			set_files_reviewed = reviews_api.set_files_reviewed,
		},
		-- tasks = {
		-- 	add_task = nil,
		-- 	edit_task = nil,
		-- 	delete_task = nil,
		-- },
		pipelines = require("atlas.pulls.pipelines.github"),
		ui = {
			detail = ui_detail,
			repository = ui_repository,
		},
	},
}
