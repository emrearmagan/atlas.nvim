local browse = require("atlas.commands.browse")
local command = require("atlas.commands.open")
local config = require("atlas.config")
local git = require("atlas.core.git")
local issue_detail = require("atlas.issues.ui.detail")
local notify = require("atlas.core.notify")
local pipelines = require("atlas.commands.pipelines")
local pull_detail = require("atlas.pulls.ui.detail")

local issues = require("atlas.issues.providers.github")
local pulls = require("atlas.pulls.providers.github")

describe("commands.open", function()
	local repository, pull_result, pull_error, issue_result, issue_error, branch_pulls
	local search_view, fetch_pull_refs, fetch_issue_refs, notify_error, open_pull, open_issue, open_pipeline, open_browse

	before_each(function()
		repository = {
			provider = "github",
			domain = "pulls",
			entity = "repo",
			host = "github.com",
			repo_full_name = "owner/repo",
			url = "https://github.com/owner/repo",
		}
		pull_result, pull_error = nil, "Pull request not found"
		issue_result, issue_error = nil, "Issue not found"
		branch_pulls = {}
		config.options = { providers = { github = {} } }

		search_view = spy.on(pulls, "search_view")
		stub(pulls.capabilities.core, "fetch_pullrequests", function(_, _, done)
			done({ items = branch_pulls }, nil)
		end)
		fetch_pull_refs = stub(pulls.capabilities.core, "fetch_by_refs", function(_, _, done)
			done(pull_result and { pull_result } or {}, pull_error)
		end)
		fetch_issue_refs = stub(issues.capabilities.core, "fetch_by_refs", function(_, _, done)
			done(issue_result and { issue_result } or {}, issue_error)
		end)
		stub(git, "default_cwd", "/repo")
		stub(git, "local_repository", function(_, on_done)
			on_done(repository, nil)
		end)
		stub(git, "current_branch", function(_, on_done)
			on_done("feature/x", nil)
		end)
		notify_error = stub(notify, "error")
		stub(notify, "loading")
		stub(notify, "clear")
		open_pull = stub(pull_detail, "open")
		open_issue = stub(issue_detail, "open")
		open_pipeline = stub(pipelines, "open")
		open_browse = stub(browse, "open")
	end)

	it("opens each link in the view that shows it", function()
		local pr = "https://github.com/owner/repo/pull/42"
		local checks = pr .. "/checks"
		local run = "https://github.com/owner/repo/actions/runs/9"
		local releases = "https://github.com/owner/repo/releases"
		command.open(pr)
		assert.stub(open_pull).was.called_with({ id = 42, repo_full_name = "owner/repo" }, match._)
		command.open(checks)
		assert.stub(open_pipeline).was.called_with(checks)
		command.open(run)
		assert.stub(open_pipeline).was.called_with(run)
		command.open(releases)
		assert.stub(open_browse).was.called_with(releases, "releases")
		assert.stub(open_pull).was.called(1)
	end)

	it("opens the pull request of the current branch for dot", function()
		local pr = { id = 7, title = "Feature", state = "open" }
		branch_pulls = { pr, { id = 8, title = "Old", state = "merged" } }

		command.open(".")

		assert.spy(search_view).was.called_with({ repository = "owner/repo", branch = "feature/x" })
		assert.stub(open_pull).was.called_with(pr, match._)
	end)

	it("reports a branch without an open pull request", function()
		branch_pulls = { { id = 8, title = "Old", state = "merged" } }

		command.open(".")

		assert.stub(open_pull).was.called(0)
		assert.stub(notify_error).was.called(1)
		assert.stub(notify_error).was.called_with("No open pull request for branch feature/x", match._)
	end)

	it("opens the pull request when a number matches one", function()
		pull_result, pull_error = { id = 42, title = "PR" }, nil

		command.open("#42")

		assert.stub(open_pull).was.called_with(pull_result, match._)
		assert.stub(open_issue).was.called(0)
	end)

	it("falls back from a missing PR to the issue in the same repository", function()
		issue_result, issue_error = { key = "owner/repo#42", title = "Issue" }, nil

		command.open("42")

		assert.stub(open_issue).was.called_with(issue_result, match._)
		assert.stub(open_pull).was.called(0)
	end)

	it("opens other/project#7 in that project, on the host of the given repository", function()
		local given = repository
		repository = nil
		pull_result, pull_error = { id = 7, title = "PR" }, nil
		local back = function() end

		command.open("other/project#7", { repository = given, back = back })

		assert.stub(fetch_pull_refs).was.called_with({ { id = 7, repo_full_name = "other/project" } }, match._, match._)
		assert.stub(open_pull).was.called_with(pull_result, { provider = pulls, back = back })
	end)

	it("requires local repository context for a number", function()
		repository = nil
		command.open("42")

		assert.stub(notify_error).was.called_with("No supported Git repository found for 42", match._)
	end)

	it("reports a provider that is not configured", function()
		config.options = { providers = {} }

		command.open("https://github.com/owner/repo/pull/42")
		command.open("#42")

		assert.stub(notify_error).was.called(2)
		assert.stub(notify_error).was.called_with("GitHub is not configured", match._)
		assert.stub(fetch_pull_refs).was.called(0)
		assert.stub(fetch_issue_refs).was.called(0)
		assert.stub(open_pull).was.called(0)
	end)
end)
