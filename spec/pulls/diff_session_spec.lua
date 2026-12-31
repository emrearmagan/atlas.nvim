local Session = require("atlas.pulls.diff.session")

local PATH = "lua/init.lua"
local HUNKS = {
	{ old_start = 0, old_count = 0, new_start = 1, new_count = 2 },
	{ old_start = 10, old_count = 1, new_start = 12, new_count = 2 },
}

local function session(edits)
	local full_range = {}
	return setmetatable({
		full_range = full_range,
		range = edits and full_range or {},
		commits = {},
		worktree_root = edits and "/worktree" or nil,
		hunks = { base = {}, head = { [PATH] = HUNKS } },
	}, Session)
end

describe("diff session lines", function()
	it("moves comments along with your edits, also on lines you changed", function()
		local edited = session(true)
		assert.same({ 7, 7 }, { edited:screen_range(PATH, "RIGHT", 5, 5) })
		assert.same({ 12, 12 }, { edited:screen_range(PATH, "RIGHT", 10, 10) })
		assert.same({ 3, 3 }, { edited:screen_range(PATH, "LEFT", 3, 3) })
	end)

	it("hides comments on lines other commits change", function()
		assert.same({}, { session(nil):screen_range(PATH, "RIGHT", 10, 10) })
	end)

	it("finds PR lines for new comments, but not on lines you added", function()
		local edited = session(true)
		assert.same({ nil, 5 }, { edited:pr_range(PATH, "RIGHT", nil, 7) })
		assert.same({}, { edited:pr_range(PATH, "RIGHT", nil, 1) })
	end)

	it("moves outdated lines along with your edits", function()
		local edited = session(true)
		edited.review_context = { reviewed_files = {}, outdated_files = { [PATH] = "abc123" } }
		edited.outdated_hunks = { [PATH] = { { old_start = 4, old_count = 1, new_start = 4, new_count = 1 } } }
		assert.same({ 6 }, edited:outdated_lines(PATH))
	end)
end)
