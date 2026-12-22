local normalizer = require("atlas.pulls.providers.github.api.mapper")
local issue_mapper = require("atlas.issues.providers.github.api.mapper")
local github_mapper = require("atlas.providers.github.mapper")

local function base_raw()
	return {
		number = 42,
		title = "My PR",
		body = "Description",
		state = "OPEN",
		isDraft = false,
		headRefName = "feature",
		headRefOid = "abc123",
		baseRefName = "main",
		baseRefOid = "def456",
		createdAt = "2024-01-01T00:00:00Z",
		updatedAt = "2024-01-02T00:00:00Z",
		url = "https://github.com/owner/repo/pull/42",
		repository = {
			name = "repo",
			nameWithOwner = "owner/repo",
			url = "https://github.com/owner/repo",
			sshUrl = "git@github.com:owner/repo.git",
		},
		author = { login = "alice", name = "Alice Example", id = "1" },
	}
end

describe("GitHub issue mapping", function()
	local function issue_raw()
		return {
			id = "I_1",
			number = 42,
			title = "My issue",
			state = "OPEN",
			repository = { nameWithOwner = "owner/repo" },
		}
	end

	it("maps GitHub milestone progress and sub-issues", function()
		local raw = issue_raw()
		raw.milestone = {
			number = 7,
			title = "v1",
			progressPercentage = 50,
			openIssues = { totalCount = 1 },
			closedIssues = { totalCount = 1 },
		}
		raw.subIssues = { nodes = { vim.tbl_extend("force", issue_raw(), { id = "I_2", number = 43 }) } }

		local details = assert(issue_mapper.to_issue_details(raw))

		assert.equal(7, details.milestone.number)
		assert.equal(50, details.milestone.progress_percentage)
		assert.equal(1, details.milestone.open_issues)
		assert.equal(1, details.milestone.closed_issues)
		assert.equal("owner/repo#43", details.sub_issues[1].key)
		assert.equal(43, details.sub_issues[1].number)
	end)

	it("maps the issue type with a colorscheme highlight for its color", function()
		local raw = vim.tbl_extend("force", issue_raw(), {
			viewerCanType = true,
			issueType = { id = "IT_1", name = "Bug", color = "RED", description = "An unexpected problem" },
		})

		local issue = assert(issue_mapper.to_issue(raw))
		local details = assert(issue_mapper.to_issue_details(raw))

		assert.equal("Bug", issue.type.name)
		assert.equal("An unexpected problem", issue.type.description)
		assert.equal("AtlasIssueTypeRed", issue.icon.hl_group)
		assert.is_true(issue.can_set_type)
		assert.same(issue.type, details.type)
	end)

	it("maps the issue status, or open and closed without one", function()
		local in_progress = assert(issue_mapper.to_issue(vim.tbl_extend("force", issue_raw(), {
			status = { id = "IS_1", name = "In progress", category = { key = "started" } },
		})))
		local closed = assert(issue_mapper.to_issue(vim.tbl_extend("force", issue_raw(), { state = "CLOSED" })))

		assert.same(
			{ "In progress", "IS_1", "in_progress" },
			{ in_progress.status, in_progress.status_id, in_progress.status_category }
		)
		assert.same({ "Closed", "closed", "done" }, { closed.status, closed.status_id, closed.status_category })
	end)

	it("leaves the type empty and falls back to muted for unknown colors", function()
		local issue = assert(issue_mapper.to_issue(vim.tbl_extend("force", issue_raw(), { issueType = vim.NIL })))
		local custom = assert(issue_mapper.to_issue_type({ id = "IT_2", name = "Spike", color = "TEAL" }))

		assert.is_nil(issue.type)
		assert.is_nil(issue.icon)
		assert.is_false(issue.can_set_type)
		assert.equal("AtlasTextMuted", custom.icon.hl_group)
	end)
end)

describe("normalize_pr author.name", function()
	it("uses author.name and falls back to login when it is missing", function()
		for _, case in ipairs({
			{ label = "set", value = "Alice Example", expected = "Alice Example" },
			{ label = "nil", expected = "alice" },
			{ label = "vim.NIL", value = vim.NIL, expected = "alice" },
			{ label = "empty string", value = "", expected = "alice" },
		}) do
			local raw = base_raw()
			raw.author.name = case.value
			local pr = normalizer.to_pull_request(raw)
			assert.are.equal(case.expected, pr.author.name, case.label)
		end
	end)
end)

describe("GitHub descriptions", function()
	it("maps a pull request description as a comment only when it has an id", function()
		local comment = assert(normalizer.to_description(vim.tbl_extend("force", base_raw(), { id = "PR_1" })))

		assert.equal("PR_1", comment.id)
		assert.equal("Description", comment.body)
		assert.is_nil(normalizer.to_description(base_raw()))
	end)
end)

describe("GitHub reactions", function()
	it("maps known reaction groups that have reactors", function()
		local reactions = github_mapper.graphql_reactions({
			{
				content = "HOORAY",
				viewerHasReacted = true,
				reactors = { totalCount = 2, nodes = { { login = "bob" } } },
			},
			{ content = "HEART", reactors = { totalCount = 0 } },
			{ content = "UNKNOWN", reactors = { totalCount = 1 } },
		})

		assert.same(
			{ { name = "tada", count = 2, users = { { name = "bob", username = "bob" } }, reacted = true } },
			reactions
		)
	end)
end)

describe("GitHub reviewer decisions", function()
	it("keeps an active review request pending after an earlier decision", function()
		local raw = base_raw()
		raw.reviews = {
			nodes = {
				{ state = "APPROVED", author = { id = "2", login = "reviewer", name = "Reviewer" } },
			},
		}
		raw.reviewRequests = {
			nodes = {
				{ requestedReviewer = { id = "2", login = "reviewer", name = "Reviewer" } },
			},
		}

		local reviewers = assert(normalizer.to_reviewers(raw))

		assert.equal("pending", reviewers[1].decision)
	end)

	it("keeps an approval after a later comment", function()
		local raw = base_raw()
		raw.reviews = {
			nodes = {
				{ state = "APPROVED", author = { id = "2", login = "reviewer", name = "Reviewer" } },
				{ state = "COMMENTED", author = { id = "2", login = "reviewer", name = "Reviewer" } },
			},
		}

		local reviewers = assert(normalizer.to_reviewers(raw))

		assert.equal(1, #reviewers)
		assert.equal("approved", reviewers[1].decision)
		assert.equal("participant", reviewers[1].role)
	end)

	it("maps latest reviews and requested reviewers from the list query", function()
		local raw = base_raw()
		raw.latestReviews = {
			nodes = {
				{ state = "APPROVED", author = { id = "2", login = "alice", name = "Alice" } },
				{ state = "CHANGES_REQUESTED", author = { id = "3", login = "bob", name = "Bob" } },
			},
		}
		raw.reviewRequests = {
			nodes = {
				{ requestedReviewer = { id = "4", login = "carol", name = "Carol" } },
			},
		}

		local pr = assert(normalizer.to_pull_request(raw))
		local by_username = {}
		for _, reviewer in ipairs(pr.reviewers) do
			by_username[reviewer.provider_id] = reviewer
		end

		assert.equal(3, #pr.reviewers)
		assert.equal("approved", by_username.alice.decision)
		assert.equal("changes_requested", by_username.bob.decision)
		assert.equal("pending", by_username.carol.decision)
	end)

	it("removes a dismissed decision", function()
		local raw = base_raw()
		raw.reviews = {
			nodes = {
				{ state = "APPROVED", author = { id = "2", login = "reviewer", name = "Reviewer" } },
				{ state = "DISMISSED", author = { id = "2", login = "reviewer", name = "Reviewer" } },
			},
		}

		assert.same({}, normalizer.to_reviewers(raw))
	end)
end)

describe("review thread resolution", function()
	local function review_comment(reply_to)
		return {
			id = "PRRC_1",
			body = "Review comment",
			createdAt = "2024-01-01T00:00:00Z",
			author = { login = "author", databaseId = 2 },
			replyTo = reply_to,
			pullRequestReview = { state = "COMMENTED" },
		}
	end

	local function resolved_thread()
		return {
			id = "PRRT_1",
			isResolved = true,
			isOutdated = false,
			resolvedBy = { login = "resolver", databaseId = 3 },
		}
	end

	it("maps the resolver onto a resolved root comment", function()
		local comment = normalizer.to_review_comment(review_comment(nil), resolved_thread(), nil)

		assert.same({ name = "resolver", id = "3", username = "resolver" }, comment.resolved_by)
		assert.is_nil(comment.resolved_at)
	end)

	it("does not map the resolver onto replies", function()
		local comment = normalizer.to_review_comment(review_comment({ id = "PRRC_1" }), resolved_thread(), "PRRC_1")

		assert.is_nil(comment.resolved_by)
	end)
end)

describe("GitHub comment author roles", function()
	local function roles(association, author)
		return issue_mapper.to_comment({ id = "IC_1", authorAssociation = association, author = author }, "alice").author_roles
	end

	it("maps the association and marks the issue author", function()
		assert.same({ "Author", "Owner" }, roles("OWNER", { login = "alice" }))
		assert.same({ "Member" }, roles("MEMBER", { login = "bob" }))
		assert.same({ "First-time contributor" }, roles("FIRST_TIMER", { login = "bob" }))
	end)

	it("marks bots and skips associations GitHub does not show", function()
		assert.same({ "Bot" }, roles("NONE", { __typename = "Bot", login = "ci-bot" }))
		assert.is_nil(roles("MANNEQUIN", { login = "imported-user" }))
		assert.is_nil(roles(nil, vim.NIL))
	end)

	it("maps review comments against the pull request author", function()
		local node = { id = "RC_1", authorAssociation = "COLLABORATOR", author = { login = "alice" } }
		assert.same({ "Author", "Collaborator" }, normalizer.to_review_comment(node, {}, nil, "alice").author_roles)
	end)
end)

describe("GitHub pull request stacks", function()
	it("maps a stack summary onto the pull request", function()
		local raw = base_raw()
		raw.stackEntry = { position = 2, stack = { size = 5 } }

		local pr = normalizer.to_pull_request(raw)

		assert.same({ position = 2, size = 5 }, pr.stack)
	end)

	it("maps stack entries onto pull request details", function()
		local raw = base_raw()
		raw.stackEntry = {
			position = 2,
			stack = {
				size = 3,
				entries = {
					nodes = {
						{ position = 1, pullRequest = { number = 10 } },
						{ position = 2, pullRequest = { number = 11 } },
						{ position = 3, pullRequest = vim.NIL },
					},
				},
			},
		}

		local details = normalizer.to_pull_request_details(raw)

		assert.same({
			position = 2,
			size = 3,
			entries = {
				{ position = 1, number = 10 },
				{ position = 2, number = 11 },
				{ position = 3 },
			},
		}, details.stack)
	end)

	it("leaves stack nil when the pull request is not stacked", function()
		local raw = base_raw()
		raw.stackEntry = vim.NIL

		assert.is_nil(normalizer.to_pull_request(raw).stack)
		assert.is_nil(normalizer.to_pull_request_details(raw).stack)
	end)
end)

describe("GitHub auto-merge", function()
	it("maps the auto-merge method and leaves it nil when auto-merge is off", function()
		for _, case in ipairs({
			{ label = "enabled", value = { mergeMethod = "SQUASH" }, expected = "SQUASH" },
			{ label = "missing" },
			{ label = "vim.NIL", value = vim.NIL },
		}) do
			local raw = base_raw()
			raw.autoMergeRequest = case.value

			assert.are.equal(case.expected, normalizer.to_pull_request(raw).auto_merge_method, case.label)
		end
	end)
end)
