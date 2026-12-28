local diff = require("atlas.core.git.diff")
local notes = require("atlas.pulls.notes")
local renderer = require("atlas.pulls.notes.ui.renderer")

local function note(start_line, end_line)
	return { id = "note_1", file_path = "lua/a.lua", commit = "abc123", start_line = start_line, end_line = end_line }
end

describe("pulls.notes", function()
	describe("locate", function()
		local original_hunks, changes, calls

		before_each(function()
			original_hunks = diff.hunks
			changes, calls = {}, 0
			---@diagnostic disable-next-line: duplicate-set-field
			diff.hunks = function(_, _, _, done)
				calls = calls + 1
				done(changes)
			end
		end)

		after_each(function()
			diff.hunks = original_hunks
		end)

		it("does not fetch changes for file notes", function()
			local result
			notes.locate("/repo", "def456", { note() }, function(positions)
				result = positions
			end)
			assert.same({ note_1 = { outdated = false } }, result)
			assert.equal(0, calls)
		end)

		it("keeps file notes current when a line note's commit is unavailable", function()
			changes = nil
			local file_note = note()
			file_note.id = "file_note"
			local result
			notes.locate("/repo", "def456", { note(12, 14), file_note }, function(positions)
				result = positions
			end)
			assert.same({
				note_1 = { start_line = 12, end_line = 14, outdated = true },
				file_note = { outdated = false },
			}, result)
		end)
	end)

	describe("rendering", function()
		it("renders file notes without a line range", function()
			assert.is_nil(renderer.line_range(note()))
			assert.same(
				{ { " Note " }, { "[ISSUE]", "AtlasLogError" }, { " lua/a.lua " } },
				renderer.note_title("issue", note())
			)
		end)

		it("keeps line ranges for line notes", function()
			assert.equal(" lua/a.lua:12 ", renderer.note_title("note", note(12, 12))[3][1])
			assert.equal(" lua/a.lua:12-14 ", renderer.note_title("suggestion", note(12, 14))[3][1])
		end)
	end)
end)
