local M = {}

local form = require("atlas.ui.form")
local utils = require("atlas.ui.shared.utils")

---@param buf integer
---@param content PullsCreateDescription
function M.render(buf, content)
	if not utils.buffer.valid(buf) then
		return
	end

	local lines = vim.tbl_map(function(commit)
		return string.format("%s  %s", commit.short_hash, commit.subject)
	end, content.commits)
	if #lines == 0 then
		lines[1] = "No commits"
	end
	if #content.diffstat > 0 then
		lines[#lines + 1] = ""
		vim.list_extend(lines, content.diffstat)
	end

	vim.bo[buf].modifiable = true
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
end

---@param buf integer
---@param editor AtlasForm
---@param content PullsCreateDescription
function M.open(buf, editor, content)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].undolevels = -1
	vim.api.nvim_buf_set_name(buf, string.format("atlas://form/%d/commits", editor.editor_buf))
	M.render(buf, content)

	local win = vim.api.nvim_open_win(buf, false, {
		split = "below",
		win = editor.editor_win,
		height = math.max(8, math.min(15, math.floor(vim.o.lines * 0.3))),
	})
	local options = vim.wo[win]
	options.number = false
	options.relativenumber = false
	options.list = false
	options.signcolumn = "no"
	options.foldcolumn = "0"
	options.statuscolumn = ""
	options.cursorline = false
	options.foldenable = false
	options.wrap = false
	options.winfixheight = true
	options.winbar = "Commits"

	editor.statusline:attach(win)
	require("atlas.ui.form.keymaps").setup(editor, editor.opts.close or form.close, { buf })
end

return M
