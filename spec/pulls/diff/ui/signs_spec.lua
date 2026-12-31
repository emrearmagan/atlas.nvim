local signs = require("atlas.pulls.diff.ui.signs")

describe("pulls.diff.ui.signs", function()
	local ns = vim.api.nvim_create_namespace("atlas.test.signs")
	local buf
	local hunks = {
		{ old_start = 1, old_count = 1, new_start = 0, new_count = 0 },
		{ old_start = 1, old_count = 0, new_start = 2, new_count = 1 },
		{ old_start = 2, old_count = 1, new_start = 3, new_count = 1 },
		{ old_start = 3, old_count = 2, new_start = 4, new_count = 0 },
	}

	before_each(function()
		buf = vim.api.nvim_create_buf(false, true)
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "a", "b", "c", "d" })
	end)

	after_each(function()
		vim.api.nvim_buf_delete(buf, { force = true })
	end)

	local function placed()
		local result = {}
		for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
			result[mark[2] + 1] = vim.trim(mark[4].sign_text) .. " " .. mark[4].sign_hl_group
		end
		return result
	end

	it("marks added, changed and removed lines on the right", function()
		signs.render(ns, buf, "RIGHT", hunks)

		assert.are.same({
			"▔ AtlasGitSignDelete",
			"┃ AtlasGitSignAdd",
			"┃ AtlasGitSignChange",
			"▁ AtlasGitSignDelete",
		}, placed())
	end)

	it("marks removed and changed lines on the left", function()
		signs.render(ns, buf, "LEFT", hunks)

		assert.are.same({
			"┃ AtlasGitSignDelete",
			"┃ AtlasGitSignChange",
			"┃ AtlasGitSignDelete",
			"┃ AtlasGitSignDelete",
		}, placed())
	end)

	for status, group in pairs({ added = "AtlasGitSignAdd", deleted = "AtlasGitSignDelete" }) do
		it("marks every line of a " .. status .. " file", function()
			signs.render(ns, buf, "RIGHT", {}, status)

			local expected = {}
			for line = 1, 4 do
				expected[line] = "┃ " .. group
			end
			assert.are.same(expected, placed())
		end)
	end
end)
