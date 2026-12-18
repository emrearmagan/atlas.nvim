local detail = require("atlas.issues.providers.linear.ui.detail")

---@param fields IssuesDetailHeaderField[]
---@return table<string, string>
local function values(fields)
	local by_label = {}
	for _, field in ipairs(fields) do
		by_label[field.label] = field.value
	end
	return by_label
end

---@type LinearIssue
local issue = {
	key = "ENG-42",
	title = "Fix login",
	status = "Todo",
	status_id = "unstarted",
	priority = "Low",
	priority_value = 4,
	story_points = 1,
	duedate = "2026-10-10",
	team = { id = "team-id", key = "ENG", name = "Engineering" },
	project = { id = "old-project", name = "Old project" },
	cycle = { id = "old-cycle", number = 1 },
	assignee = { id = "user-1", name = "Ada" },
	reporter = { id = "user-2", name = "Sam" },
}

describe("Linear detail header_fields", function()
	it("uses the list issue while details are loading", function()
		local got = values(detail.header_fields(issue, nil, true))
		assert.equal("Todo", got.Status)
		assert.equal("Low", got.Priority)
		assert.equal("1", got.Estimate)
		assert.equal("2026-10-10", got.Due)
		assert.equal("Old project", got.Project)
		assert.equal("Cycle 1", got.Cycle)
		assert.equal("Ada", got.Assignee)
		assert.equal("Engineering", got.Team)
	end)

	it("prefers the loaded details, including fields cleared since the list loaded", function()
		---@type LinearIssueDetails
		local details = {
			description = "",
			assignees = {},
			labels = {},
			state = { id = "state-2", name = "In Progress", type = "started", color = "#f2c94c" },
			priority = "Urgent",
			priority_value = 1,
			story_points = 5,
			team = { id = "team-id", key = "ENG", name = "Engineering" },
			project = { id = "new-project", name = "New project" },
			cycle = { id = "new-cycle", name = "October", number = 2 },
		}
		local got = values(detail.header_fields(issue, details, false))
		assert.equal("In Progress", got.Status)
		assert.equal("Urgent", got.Priority)
		assert.equal("5", got.Estimate)
		assert.is_nil(got.Due)
		assert.equal("New project", got.Project)
		assert.equal("October", got.Cycle)
		assert.equal("Unassigned", got.Assignee)
		assert.equal("Sam", got.Author)
	end)
end)
