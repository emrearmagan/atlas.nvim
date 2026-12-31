local diff = require("atlas.core.git.diff")
local git = require("atlas.core.git")

---@return DiffHunk
local function hunk(old_start, old_count, new_start, new_count)
	return { old_start = old_start, old_count = old_count, new_start = new_start, new_count = new_count }
end

describe("core.git.diff", function()
	it("moves a range by the lines added or removed before it", function()
		for _, case in ipairs({
			{ {}, 12, 14 },
			{ { hunk(5, 0, 6, 2) }, 14, 16 },
			{ { hunk(3, 2, 2, 0) }, 10, 12 },
			{ { hunk(15, 1, 15, 1) }, 12, 14 },
		}) do
			assert.same({ case[2], case[3] }, { diff.map_range(case[1], "LEFT", 12, 14) })
		end
	end)

	it("returns nothing when the range itself changed", function()
		for _, hunks in ipairs({ { hunk(14, 1, 14, 1) }, { hunk(12, 0, 13, 1) } }) do
			assert.same({}, { diff.map_range(hunks, "LEFT", 12, 14) })
		end
	end)

	it("lists every file as unchanged, without submodules or conflicts", function()
		local outputs = {
			["ls-tree"] = table.concat(
				{ "100644 blob a1\tsrc/a.lua", "160000 commit b1\tvendor/lib", "120000 blob c1\tlink", "" },
				"\0"
			),
			["ls-files"] = table.concat(
				{ "100644 a2 0\tsrc/a.lua", "160000 b2 0\tvendor/lib", "100644 c2 2\tconflict.lua", "" },
				"\0"
			),
		}
		stub(git, "run", function(args, _, on_done)
			on_done({ code = 0, stdout = outputs[args[1]], stderr = "" })
		end)

		local function list(revision)
			local listed
			diff.list_files("/repo", revision, function(files)
				listed = vim.tbl_map(function(file)
					return { file.path, file.status, file.old_blob, file.new_blob }
				end, assert(files))
			end)
			return listed
		end

		assert.same({ { "src/a.lua", "unchanged", "a1", "a1" }, { "link", "unchanged", "c1", "c1" } }, list("HEAD"))
		assert.same({ { "src/a.lua", "unchanged", "a2", "a2" } }, list(nil))
	end)
end)
