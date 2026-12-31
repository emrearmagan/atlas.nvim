local highlights = require("atlas.ui.highlights")
local background = vim.o.background

describe("ui.highlights", function()
	local theme

	local function get(name)
		local hl = vim.api.nvim_get_hl(0, { name = name })
		hl.cterm = nil
		return hl
	end

	local function setup()
		for name, opts in pairs(theme) do
			vim.api.nvim_set_hl(0, name, opts)
		end
		highlights.setup()
	end

	before_each(function()
		vim.cmd("highlight clear")
		theme = {
			Normal = { fg = 0x1c1e26, bg = 0xffffff },
			Comment = { fg = 0x6c6f85, italic = true },
			NonText = { fg = 0x8a8fa3 },
			CursorLine = { bg = 0xf1f2f4 },
			NormalFloat = {},
			Pmenu = { bg = 0xeef1f8 },
			StatusLine = { fg = 0x1c1e26, bg = 0xeef1f8 },
			FloatBorder = { fg = 0x9ca0b0 },
			Function = { fg = 0x1e66f5 },
			Identifier = { fg = 0x2f7d32 },
			Statement = { fg = 0xdf8e1d },
			String = { fg = 0x40a02b },
			Constant = { fg = 0xd20f39 },
			Type = { fg = 0xdf8e1d },
			Special = { fg = 0x8839ef },
			DiagnosticOk = { fg = 0x40a02b },
			DiagnosticInfo = { fg = 0x0ea5e9 },
			DiagnosticWarn = { fg = 0xdf8e1d },
			DiagnosticError = { fg = 0xd20f39 },
			DiagnosticHint = { fg = 0x7287fd },
			DiagnosticVirtualTextError = { fg = 0xd20f39 },
			ErrorMsg = {},
		}
	end)

	after_each(function()
		vim.o.background = background
		vim.g.terminal_color_5 = nil
	end)

	it("takes only the foreground for status colors", function()
		theme.DiagnosticInfo = { fg = 0x0ea5e9, italic = true }
		setup()

		assert.are.same({ fg = 0x40a02b, default = true }, get("AtlasTextPositive"))
		assert.are.same({ fg = 0x0ea5e9, default = true }, get("AtlasPRMerged"))
		assert.are.same({ fg = 0x0ea5e9, default = true }, get("AtlasLogInfo"))
	end)

	it("derives the remaining groups from the colorscheme", function()
		setup()

		assert.are.same({ fg = 0x6c6f85, default = true }, get("AtlasTextMuted"))
		assert.are.same({ fg = 0x9ca0b0, default = true }, get("AtlasBorder"))
		assert.are.same({ bg = 0xeef1f8, default = true }, get("AtlasCodeBackground"))
		assert.are.same({ bg = 0xeef1f8, default = true }, get("AtlasFooterBackground"))
		assert.are.same({ fg = 0x1c1e26, bg = 0xeef1f8, bold = true, default = true }, get("AtlasFooterActive"))
		assert.are.same({ bg = 0x40a02b, fg = 0xffffff, bold = true, default = true }, get("AtlasPROpenChip"))
		assert.are.same({ fg = 0x1e66f5, bold = true, default = true }, get("AtlasMarkdownHeading2"))
	end)

	it("builds the dynamic palette from standard highlights", function()
		setup()

		assert.are.same({ fg = 0x1e66f5, default = true }, get("AtlasDynColor01"))
		assert.are.same({ bg = 0x1e66f5, fg = 0xffffff, bold = true, default = true }, get("AtlasDynBgColor01"))
	end)

	it("keeps chip names and colors stable for provider colors", function()
		setup()
		local name = highlights.chip("#40a02b")

		assert.are.equal("AtlasChip_40a02b_ffffff", name)
		assert.are.same({ bg = 0x40a02b, fg = 0xffffff, bold = true, default = true }, get(name))
		assert.are.equal(name, highlights.chip(0x40a02b))
		assert.are.equal("AtlasTextMuted", highlights.chip("not-a-color"))
	end)

	it("builds label highlights from provider colors", function()
		setup()

		assert.are.equal("AtlasLabel_40a02b", highlights.label("#40a02b"))
		assert.is_not_nil(get("AtlasLabel_40a02b").fg)
		assert.are.equal("AtlasLabel_40a02b", highlights.label(0x40a02b))
		assert.are.equal("AtlasTextMuted", highlights.label("not-a-color"))
	end)

	it("tints labels against the line background with a transparent theme", function()
		vim.o.background = "dark"
		theme.Normal = { fg = 0xcdd6f4 }
		theme.Pmenu = { bg = 0x313244 }
		setup()
		highlights.label("#40a02b")

		assert.are.same({ fg = 0x4ec234, bg = 0x344640, bold = true }, get("AtlasLabel_40a02b"))
	end)

	it("derives every GitHub issue type color from the colorscheme", function()
		vim.g.terminal_color_5 = "#8839ef"
		setup()

		assert.are.same({ fg = 0x6c6f85, default = true }, get("AtlasIssueTypeGray"))
		assert.are.same({ fg = 0xd20f39, default = true }, get("AtlasIssueTypeRed"))
		assert.are.same({ fg = 0xd94f2b, default = true }, get("AtlasIssueTypeOrange"))
		assert.are.same({ fg = 0x8839ef, default = true }, get("AtlasIssueTypePurple"))
		assert.are.same({ fg = 0xad2494, default = true }, get("AtlasIssueTypePink"))
	end)

	it("uses the accent for purple without a terminal palette", function()
		setup()

		assert.are.same({ fg = 0x1e66f5, default = true }, get("AtlasIssueTypePurple"))
	end)

	it("maps identifiers to a stable palette", function()
		assert.are.equal(highlights.dynamic_for("alice"), highlights.dynamic_for("alice"))
		assert.is_truthy(highlights.dynamic_for("alice"):match("^AtlasDynColor%d%d$"))
		assert.is_truthy(highlights.dynamic_for_bg("alice"):match("^AtlasDynBgColor%d%d$"))
		assert.is_nil(highlights.dynamic_for(nil))
		assert.is_nil(highlights.dynamic_for_bg(""))
	end)

	it("does not require a colorscheme", function()
		for name in pairs(theme) do
			theme[name] = {}
		end
		assert.has_no.errors(setup)
		assert.are.same({ default = true }, get("AtlasTextMuted"))
		assert.are.same({ default = true }, get("AtlasCodeBackground"))
		assert.are.same({ bold = true, default = true }, get("AtlasPROpenChip"))
	end)
end)
