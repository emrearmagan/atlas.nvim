describe("ui.border", function()
	local border = require("atlas.ui.border")
	local original_winborder

	-- 'winborder' only exists on 0.11+
	if vim.fn.exists("+winborder") == 0 then
		return
	end

	before_each(function()
		original_winborder = vim.o.winborder
	end)

	after_each(function()
		vim.o.winborder = original_winborder
	end)

	it("defaults to rounded", function()
		vim.o.winborder = ""
		assert.are.equal("rounded", border.get())
		assert.are.equal("╭", border.chars().top_left)
	end)

	it("follows winborder", function()
		vim.o.winborder = "single"
		assert.are.equal("single", border.get())
		assert.are.same({
			top_left = "┌",
			top_right = "┐",
			bottom_left = "└",
			bottom_right = "┘",
			horizontal = "─",
			vertical = "│",
		}, border.chars())
	end)

	it("splits a comma-separated winborder and keeps rounded corners", function()
		vim.o.winborder = "+,-,+,|,+,-,+,|"
		assert.are.same({ "+", "-", "+", "|", "+", "-", "+", "|" }, border.get())
		assert.are.equal("╭", border.chars().top_left)
	end)
end)
