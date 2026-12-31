local preview = require("atlas.ui.components.code_preview")

local function syntax_spans(result)
	local spans = {}
	for _, span in ipairs(result.highlights) do
		if span.hl_group and span.hl_group:sub(1, 1) == "@" then
			spans[#spans + 1] = span
		end
	end
	return spans
end

local function fail()
	error("broken", 0)
end

describe("ui.components.code_preview", function()
	it("preserves numbered previews, selection and custom backgrounds", function()
		local result = preview.render({
			file_path = "src/main.lua",
			lines = { "local x = 1", "print(x)", "return x" },
			start_line = 8,
			line_numbers = { 12, 123, 124 },
			anchor_start = 8,
			anchor_line = 9,
			padding = 2,
			background_hl_group = "DiffChange",
		})
		assert.same({ " 12    local x = 1  ", "123    print(x)  ", "124    return x  " }, result.lines)
		assert.equal("DiffChange", result.highlights[1].line_hl_group)
		assert.equal("CursorLineNr", result.highlights[2].hl_group)
		assert.equal("CursorLineNr", result.highlights[4].hl_group)
		assert.equal("AtlasTextMuted", result.highlights[6].hl_group)
		assert.same({ line = 0, start_col = 7, end_col = 12, hl_group = "@keyword.lua" }, syntax_spans(result)[1])
	end)

	it("pads code with or without line numbers and retains the shared background", function()
		for _, case in ipairs({
			{ true, { "1    local x = 1  ", "2      " }, 5 },
			{ false, { "  local x = 1  ", "    " }, 2 },
		}) do
			local result = preview.render({
				lines = { "local x = 1", "" },
				language = "lua",
				show_line_numbers = case[1],
				padding = 2,
			})
			assert.same(case[2], result.lines)
			assert.equal("AtlasCodeBackground", result.highlights[1].line_hl_group)
			assert.same(
				{ line = 0, start_col = case[3], end_col = case[3] + 5, hl_group = "@keyword.lua" },
				syntax_spans(result)[1]
			)
		end
	end)

	it("wraps unnumbered code while preserving syntax and backgrounds", function()
		local result = preview.render({
			lines = { "local value", "" },
			language = "lua",
			show_line_numbers = false,
			padding = 1,
			width = 8,
		})
		assert.same({ " local ", " value ", "  " }, result.lines)
		assert.same({
			{ line = 0, line_hl_group = "AtlasCodeBackground" },
			{ line = 1, line_hl_group = "AtlasCodeBackground" },
			{ line = 2, line_hl_group = "AtlasCodeBackground" },
			{ line = 0, start_col = 1, end_col = 6, hl_group = "@keyword.lua" },
			{ line = 1, start_col = 1, end_col = 6, hl_group = "@variable.lua" },
		}, result.highlights)
		assert.same({ "1  local value", "2  " }, preview.render({ lines = { "local value", "" }, width = 8 }).lines)
	end)

	it("picks the parser from the language before the file path", function()
		local result = preview.render({ lines = { "let x = 1" }, language = "vim", file_path = "init.lua" })
		assert.equal("@keyword.vim", syntax_spans(result)[1].hl_group)
	end)

	it("splits multiline Unicode captures into byte ranges and skips spell captures", function()
		local result = preview.render({
			lines = { "--[[ café", "", "mañana ]]" },
			language = "lua",
			show_line_numbers = false,
			padding = 2,
		})
		assert.same({
			{ line = 0, start_col = 2, end_col = 12, hl_group = "@comment.lua" },
			{ line = 2, start_col = 2, end_col = 12, hl_group = "@comment.lua" },
		}, syntax_spans(result))
	end)

	it("keeps code plain without a language or a parser for it", function()
		for _, opts in ipairs({ {}, { language = "atlas_missing" } }) do
			local result =
				preview.render(vim.tbl_extend("force", { lines = { "local x = 1" }, show_line_numbers = false }, opts))
			assert.same({ "local x = 1" }, result.lines)
			assert.same({}, syntax_spans(result))
		end
	end)

	for _, case in ipairs({
		{ "the highlights query is missing", vim.treesitter.query, "get", function() end },
		{ "the highlights query fails", vim.treesitter.query, "get", fail },
		{
			"parsing fails",
			vim.treesitter,
			"get_string_parser",
			function()
				return { parse = fail }
			end,
		},
	}) do
		it("keeps code plain when " .. case[1], function()
			stub(case[2], case[3], case[4])
			local result = preview.render({ lines = { "local x = 1" }, language = "lua", show_line_numbers = false })
			assert.same({ "local x = 1" }, result.lines)
			assert.same({}, syntax_spans(result))
		end)
	end
end)
