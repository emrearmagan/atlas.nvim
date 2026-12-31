local suggestions = require("atlas.pulls.diff.suggestions")

---@param body string
---@param inline PullsInlineCommentPosition|nil
---@param overrides table|nil
---@return PullsComment
local function comment(body, inline, overrides)
	local value = { id = 1, body = body, inline = inline or { path = "lua/a.lua", to = 24 } }
	for key, field in pairs(overrides or {}) do
		value[key] = field
	end
	return value
end

describe("pulls.diff.suggestions", function()
	describe("format", function()
		it("fences the lines as a suggestion", function()
			assert.are.equal(
				"```suggestion\nlocal a = 1\nlocal b = 2\n```",
				suggestions.format({ "local a = 1", "local b = 2" }, "github", 1)
			)
		end)

		it("leaves the block empty to delete the lines", function()
			assert.are.equal("```suggestion\n```", suggestions.format({}, "github", 0))
		end)

		it("reaches up to the first replaced line on GitLab", function()
			assert.are.equal(
				"```suggestion:-2+0\nlocal a = 1\nlocal b = 2\n```",
				suggestions.format({ "local a = 1", "local b = 2" }, "gitlab", 2)
			)
		end)
	end)

	describe("parse", function()
		it("replaces the commented line", function()
			local value = comment("Use a constant\n```suggestion\nlocal x = 1\n```")
			assert.are.same(
				{ comment = value, path = "lua/a.lua", first = 24, last = 24, lines = { "local x = 1" } },
				suggestions.parse(value)
			)
		end)

		it("replaces the commented range", function()
			local value = comment("```suggestion\nlocal x = 1\n```", { path = "lua/a.lua", start_to = 22, to = 24 })
			local suggestion = assert(suggestions.parse(value))
			assert.are.same({ 22, 24 }, { suggestion.first, suggestion.last })
		end)

		it("reads the range from a GitLab fence", function()
			local value = comment("```suggestion:-2+1\nlocal x = 1\nlocal y = 2\n```")
			local suggestion = assert(suggestions.parse(value))
			assert.are.same({ 22, 25 }, { suggestion.first, suggestion.last })
			assert.are.same({ "local x = 1", "local y = 2" }, suggestion.lines)
		end)

		it("reads bodies with Windows line endings", function()
			local suggestion = assert(suggestions.parse(comment("Fix\r\n```suggestion\r\nlocal x = 1\r\n```")))
			assert.are.same({ "local x = 1" }, suggestion.lines)
		end)

		it("deletes the lines when the suggestion is empty", function()
			local suggestion = assert(suggestions.parse(comment("```suggestion\n```")))
			assert.are.same({}, suggestion.lines)
		end)

		it("skips comments without a suggestion", function()
			assert.is_nil(suggestions.parse(comment("Looks good")))
			assert.is_nil(suggestions.parse(comment("```lua\nlocal x = 1\n```")))
		end)

		it("skips comments that are not on a line", function()
			assert.is_nil(suggestions.parse(comment("```suggestion\nlocal x = 1\n```", { path = "lua/a.lua" })))
		end)

		it("skips comments that are closed", function()
			local body = "```suggestion\nlocal x = 1\n```"
			assert.is_nil(suggestions.parse(comment(body, nil, { deleted = true })))
			assert.is_nil(suggestions.parse(comment(body, nil, { outdated = true })))
			assert.is_nil(suggestions.parse(comment(body, nil, { state = "RESOLVED" })))
		end)
	end)

	describe("apply_lines", function()
		local head = { "a", "b", "c", "d" }

		---@param first integer
		---@param last integer
		---@param lines string[]
		---@return AtlasDiffSuggestion
		local function suggestion(first, last, lines)
			return { comment = comment(""), path = "lua/a.lua", first = first, last = last, lines = lines }
		end

		it("applies bottom up so the line numbers stay right", function()
			local lines, applied = suggestions.apply_lines(vim.deepcopy(head), {}, {
				suggestion(1, 1, { "a1", "a2" }),
				suggestion(3, 4, { "cd" }),
			})
			assert.are.same({ "a1", "a2", "b", "cd" }, lines)
			assert.are.equal(2, applied)
		end)

		it("moves a suggestion below lines that were added", function()
			local hunks = { { old_start = 0, old_count = 0, new_start = 1, new_count = 1 } }
			local lines, applied = suggestions.apply_lines(
				{ "new", "a", "b", "c", "d" },
				hunks,
				{ suggestion(2, 2, { "B" }) }
			)
			assert.are.same({ "new", "a", "B", "c", "d" }, lines)
			assert.are.equal(1, applied)
		end)

		it("skips a suggestion when its lines changed", function()
			local hunks = { { old_start = 2, old_count = 1, new_start = 2, new_count = 1 } }
			local lines, applied = suggestions.apply_lines({ "a", "x", "c", "d" }, hunks, { suggestion(2, 2, { "B" }) })
			assert.are.same({ "a", "x", "c", "d" }, lines)
			assert.are.equal(0, applied)
		end)

		it("skips overlapping suggestions", function()
			local lines, applied = suggestions.apply_lines(vim.deepcopy(head), {}, {
				suggestion(2, 3, { "bc" }),
				suggestion(3, 3, { "C" }),
			})
			assert.are.same({ "a", "b", "C", "d" }, lines)
			assert.are.equal(1, applied)
		end)
	end)

	describe("from_edit", function()
		local function hunk(old_start, old_count, new_start, new_count)
			return { old_start = old_start, old_count = old_count, new_start = new_start, new_count = new_count }
		end

		it("replaces the changed lines", function()
			local suggestion = suggestions.from_edit(hunk(2, 1, 2, 2), { "a", "B1", "B2", "c" })
			assert.are.same({ first = 2, last = 2, new_first = 2, new_last = 3, lines = { "B1", "B2" } }, suggestion)
		end)

		it("takes the line above added lines", function()
			local suggestion = suggestions.from_edit(hunk(2, 0, 3, 1), { "a", "b", "new", "c" })
			assert.are.same({ first = 2, last = 2, new_first = 2, new_last = 3, lines = { "b", "new" } }, suggestion)
		end)

		it("takes the line below lines added at the top", function()
			local suggestion = suggestions.from_edit(hunk(0, 0, 1, 1), { "new", "a", "b" })
			assert.are.same({ first = 1, last = 1, new_first = 1, new_last = 2, lines = { "new", "a" } }, suggestion)
		end)

		it("suggests nothing for deleted lines", function()
			local suggestion = suggestions.from_edit(hunk(2, 2, 1, 0), { "a", "d" })
			assert.are.same({ first = 2, last = 3, new_first = 1, new_last = 0, lines = {} }, suggestion)
		end)
	end)
end)
