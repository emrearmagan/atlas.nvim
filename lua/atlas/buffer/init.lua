local virtual_lines = require("atlas.ui.components.virtual_lines")

local M = {}

local namespace = vim.api.nvim_create_namespace("atlas.buffer")

-- Diffs of your working tree show your real buffer and draw their own there.
-- They give it back while their tab is hidden, so only the tab on screen counts.
---@type table<integer, boolean>
local diff_tabs = {}

---@param buf integer
---@param items AtlasDiffAnnotation[]
local function draw(buf, items)
	vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
	local win = vim.fn.win_findbuf(buf)[1]
	if not win or #items == 0 or diff_tabs[vim.api.nvim_get_current_tabpage()] then
		return
	end

	local annotation_ui = require("atlas.pulls.diff.ui.annotations")
	-- Whole-file items go above the first line, at 0.
	local signs, boxes = {}, {}
	for _, item in ipairs(items) do
		local line = item.end_line or 0
		if line > 0 then
			signs[line] = signs[line] or {}
			table.insert(signs[line], item)
		end
		boxes[line] = boxes[line] or {}
		table.insert(boxes[line], item)
	end

	annotation_ui.draw_signs(namespace, buf, signs)
	for line, entries in pairs(boxes) do
		vim.api.nvim_buf_set_extmark(buf, namespace, math.max(line - 1, 0), 0, {
			virt_lines = vim.api.nvim_win_call(win, function()
				return annotation_ui.render_virtual_lines(entries, vim.api.nvim_win_get_width(win), {})
			end),
			virt_lines_above = line == 0,
			virt_lines_leftcol = true,
			priority = 1100,
		})
	end

	for _, window in ipairs(vim.fn.win_findbuf(buf)) do
		virtual_lines.show_above_first_line(window)
	end
end

---@param buf integer
local function render(buf)
	if diff_tabs[vim.api.nvim_get_current_tabpage()] then
		vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
		return
	end

	local path = vim.api.nvim_buf_get_name(buf)
	-- What we drew moves with your edits until you save.
	if vim.bo[buf].buftype ~= "" or path == "" or vim.bo[buf].modified then
		return
	end

	local root = vim.fs.root(path, ".git")
	if not root then
		return
	end

	-- Loaded here, so setup stays light.
	local file = require("atlas.pulls.diff.worktree").relative_path(root, path)
	if not file then
		return
	end

	require("atlas.buffer.notes").load(root, file, function(items)
		if vim.api.nvim_buf_is_valid(buf) then
			draw(buf, items)
		end
	end)
end

function M.setup()
	local group = vim.api.nvim_create_augroup("AtlasBuffer", { clear = true })
	vim.api.nvim_create_autocmd({ "BufEnter", "TabEnter", "BufWritePost", "FileChangedShellPost" }, {
		group = group,
		callback = function(event)
			render(event.buf)
		end,
	})

	vim.api.nvim_create_autocmd("User", {
		group = group,
		pattern = { "AtlasDiffOpened", "AtlasDiffFileChanged", "AtlasDiffClosed" },
		callback = function(event)
			local tabpage = event.data.tabpage
			diff_tabs[tabpage] = event.match ~= "AtlasDiffClosed" or nil
			if diff_tabs[tabpage] then
				for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
					vim.api.nvim_buf_clear_namespace(vim.api.nvim_win_get_buf(win), namespace, 0, -1)
				end
			end
		end,
	})

	-- Scrolling back up stops at line 1 and hides what we drew above it, so bring it back.
	vim.api.nvim_create_autocmd("WinScrolled", {
		group = group,
		callback = function()
			for id, scrolled in pairs(vim.v.event) do
				local win = tonumber(id)
				if win and scrolled.topline < 0 and vim.api.nvim_win_is_valid(win) then
					local buf = vim.api.nvim_win_get_buf(win)
					if #vim.api.nvim_buf_get_extmarks(buf, namespace, { 0, 0 }, { 0, -1 }, {}) > 0 then
						virtual_lines.show_above_first_line(win)
					end
				end
			end
		end,
	})
end

return M
