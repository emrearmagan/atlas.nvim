local mapper = require("atlas.issues.providers.linear.api.mapper")
local icons = require("atlas.ui.shared.icons")

---@return AtlasIconStyle
local function icon(name)
	local glyph, hl_group = icons.get(name)
	return { icon = glyph, hl_group = hl_group }
end

describe("Linear issue mapping", function()
	it("maps dashboard identity, workflow, people, parent and team context", function()
		local issue = mapper.to_issue({
			id = "issue-uuid",
			identifier = "ENG-42",
			title = "Fix login",
			url = "https://linear.app/acme/issue/ENG-42/fix-login",
			state = { id = "state-uuid", name = "In Progress", type = "started", color = "#f2c94c" },
			priorityLabel = "High",
			priority = 2,
			assignee = { id = "user-1", name = "Ada", displayName = "ada" },
			creator = { id = "user-2", name = "Sam" },
			parent = { identifier = "ENG-1", title = "Authentication" },
			team = { id = "team-id", key = "ENG", name = "Engineering" },
			project = { id = "project-id", name = "Authentication" },
			cycle = { id = "cycle-id", name = "October delivery", number = 24 },
			estimate = 3,
			dueDate = "2026-10-10",
			createdAt = "2026-10-01T00:00:00Z",
			updatedAt = "2026-10-02T00:00:00Z",
			completedAt = vim.NIL,
			canceledAt = "2026-10-03T00:00:00Z",
			comments = { nodes = { { id = "c1" }, { id = "c2" } } },
		})

		assert.equal("issue-uuid", issue.id)
		assert.equal("ENG-42", issue.key)
		assert.equal("Fix login", issue.title)
		assert.equal("In Progress", issue.status)
		assert.equal("started", issue.status_id)
		assert.same(icon("progress"), issue.icon)
		assert.equal("High", issue.priority)
		assert.equal(2, issue.priority_value)
		assert.equal("ada", issue.assignee.username)
		assert.equal("Sam", issue.reporter.name)
		assert.same({ key = "ENG-1", title = "Authentication" }, issue.parent)
		assert.same({ id = "team-id", key = "ENG", name = "Engineering" }, issue.team)
		assert.same({ id = "project-id", name = "Authentication" }, issue.project)
		assert.same({ id = "cycle-id", name = "October delivery", number = 24 }, issue.cycle)
		assert.equal(3, issue.story_points)
		assert.equal("2026-10-10", issue.duedate)
		assert.equal("2026-10-01T00:00:00Z", issue.created_at)
		assert.equal("2026-10-02T00:00:00Z", issue.updated_at)
		assert.equal("2026-10-03T00:00:00Z", issue.closed_at)
		assert.equal(2, issue.comment_count)
	end)

	it("handles GraphQL nulls without creating users or parent references", function()
		local issue = mapper.to_issue({
			identifier = "ENG-42",
			title = "Minimal issue",
			state = vim.NIL,
			assignee = vim.NIL,
			creator = vim.NIL,
			parent = vim.NIL,
			team = vim.NIL,
			project = vim.NIL,
			cycle = vim.NIL,
			estimate = vim.NIL,
			dueDate = vim.NIL,
			completedAt = vim.NIL,
			canceledAt = vim.NIL,
		})

		assert.same({
			key = "ENG-42",
			title = "Minimal issue",
			icon = icon("fallback"),
		}, issue)
		assert.same({}, mapper.to_issues_list(vim.NIL))
		assert.same({}, mapper.to_issues_list({ vim.NIL, {}, { identifier = vim.NIL } }))
	end)

	it("retains unnamed cycle numbers and team keys for display fallbacks", function()
		local issue = mapper.to_issue({
			identifier = "ENG-42",
			team = { key = "ENG", name = vim.NIL },
			project = { name = vim.NIL },
			cycle = { name = vim.NIL, number = 24 },
		})

		assert.same({ key = "ENG", name = "" }, issue.team)
		assert.is_nil(issue.project)
		assert.same({ number = 24 }, issue.cycle)

		local missing = mapper.to_issue({
			identifier = "ENG-42",
			team = {},
			project = { name = "" },
			cycle = { name = "", number = vim.NIL },
		})
		assert.is_nil(missing.team)
		assert.is_nil(missing.project)
		assert.is_nil(missing.cycle)
	end)

	it("maps supplemental details and ignores empty labels", function()
		local details = mapper.to_issue_details({
			identifier = "ENG-42",
			title = "Fix login",
			priority = 0,
			description = "A **Markdown** description",
			assignee = { id = "user-1", name = "Ada" },
			labels = { nodes = { vim.NIL, { id = "label-id", name = "Bug", color = "#ff0000" }, { name = "" } } },
		})

		assert.equal("Fix login", details.title)
		assert.equal("ENG-42", details.key)
		assert.equal(0, details.priority_value)
		assert.is_nil(details.priority)
		assert.equal("A **Markdown** description", details.description)
		assert.equal("Ada", details.assignees[1].name)
		assert.same({ { id = "label-id", name = "Bug", color = "#ff0000" } }, details.labels)
		assert.same(
			{ description = "", assignees = {}, labels = {}, reactions = {} },
			mapper.to_issue_details({
				title = vim.NIL,
				description = vim.NIL,
				assignee = vim.NIL,
				labels = vim.NIL,
			})
		)
		assert.is_nil(mapper.to_issue_details(vim.NIL))
		local raw = { identifier = "ENG-1", projectMilestone = { name = "Beta" }, cycle = { number = 2 } }
		assert.same({ title = "Beta" }, mapper.to_issue_details(raw).milestone)
		raw.projectMilestone = vim.NIL
		assert.same({ title = "Cycle 2" }, mapper.to_issue_details(raw).milestone)
		assert.is_nil(mapper.to_issue_details(raw).is_subscribed)
		raw.subscribers = { nodes = {} }
		assert.is_false(mapper.to_issue_details(raw).is_subscribed)
		raw.subscribers = { nodes = { { id = "me" } } }
		assert.is_true(mapper.to_issue_details(raw).is_subscribed)
	end)

	it("groups reactions by emoji under atlas names and keeps the viewer's reaction ids", function()
		local me = { id = "u-me", name = "Me", displayName = "me", isMe = true }
		local bob = { id = "u-bob", name = "Bob", displayName = "bob", isMe = false }
		local reactions, ids = mapper.to_reactions({
			{ id = "r1", emoji = "+1", user = bob },
			{ id = "r2", emoji = "heart", user = bob },
			{ id = "r3", emoji = "+1", user = me },
			{ id = "r4", emoji = "-1", user = vim.NIL },
			{ id = "r5", emoji = vim.NIL, user = me },
		})
		assert.same({
			{
				name = "thumbsup",
				count = 2,
				users = {
					{ id = "u-bob", name = "Bob", username = "bob" },
					{ id = "u-me", name = "Me", username = "me" },
				},
				reacted = true,
			},
			{
				name = "heart",
				count = 1,
				users = { { id = "u-bob", name = "Bob", username = "bob" } },
				reacted = false,
			},
			{ name = "thumbsdown", count = 1, users = {}, reacted = false },
		}, reactions)
		assert.same({ ["+1"] = "r3" }, ids)
		assert.same(
			{ { name = "eyes", count = 1, users = {}, reacted = false } },
			mapper.to_issue_details({
				reactions = { { id = "r6", emoji = "eyes", user = vim.NIL } },
			}).reactions
		)
	end)
end)
