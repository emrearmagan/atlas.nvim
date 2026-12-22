local config = require("atlas.config")
local context = require("atlas.buffer.context")
local notify = require("atlas.core.notify")
local virtual_lines = require("atlas.ui.components.virtual_lines")

local M = {}

local namespace = vim.api.nvim_create_namespace("atlas.buffer.notes")

-- Diffs of your working tree show your real buffer and draw their own there.
-- They give it back while their tab is hidden, so only the tab on screen counts.
---@type table<integer, boolean>
local diff_tabs = {}

---@type table<integer, { items: AtlasDiffAnnotation[], target: AtlasStorageTarget }>
local drawn = {}

---@param buf integer
---@param items AtlasDiffAnnotation[]
---@param target AtlasStorageTarget|nil
local function draw(buf, items, target)
	vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
	drawn[buf] = nil
	local wins = vim.fn.win_findbuf(buf)
	if #items == 0 or #wins == 0 or not target or diff_tabs[vim.api.nvim_get_current_tabpage()] then
		return
	end

	drawn[buf] = { items = items, target = target }
	local win = wins[1]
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

	for _, window in ipairs(wins) do
		virtual_lines.show_above_first_line(window)
	end
end

---@param buf integer
local function render(buf)
	if diff_tabs[vim.api.nvim_get_current_tabpage()] then
		vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
		return
	end

	-- What we drew moves with your edits until you save.
	local file = context.file(buf)
	if not file or vim.bo[buf].modified then
		return
	end

	require("atlas.buffer.notes.branch").load(file, function(items, target)
		if vim.api.nvim_buf_is_valid(buf) then
			draw(buf, items, target)
		end
	end)
end

---@param buf integer
---@param range { first: integer, last: integer }|nil
function M.add(buf, range)
	local file = context.file(buf)
	if not file then
		notify.warn("Open a file in a Git repository to add a note", { vim_notify = true })
		return
	end

	-- TODO: Not sure how to nicely solve this now...
	if vim.bo[buf].modified then
		notify.warn("Save the file first", { vim_notify = true })
		return
	end

	local cursor = vim.api.nvim_win_get_cursor(0)[1]
	local first = range and range.first or cursor
	local last = range and range.last or cursor
	local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
	require("atlas.buffer.notes.branch").add(file, lines, first, last, function()
		if config.options.buffer.notes and vim.api.nvim_buf_is_valid(buf) then
			render(buf)
		end
	end)
end

---@param buf integer
---@return boolean shown
function M.hover(buf)
	local shown = drawn[buf]
	local file = context.file(buf)
	if not shown or not file or diff_tabs[vim.api.nvim_get_current_tabpage()] then
		return false
	end

	local line = vim.api.nvim_win_get_cursor(0)[1]
	local items = vim.tbl_filter(
		---@param item AtlasDiffAnnotation
		function(item)
			return item.start_line ~= nil and item.end_line ~= nil and item.start_line <= line and line <= item.end_line
		end,
		shown.items
	)
	if #items == 0 then
		return false
	end

	local notes = require("atlas.pulls.notes")

	---@param message string
	---@param ok any
	---@param err string|nil
	local function finish(message, ok, err)
		if not ok then
			notify.error(err, { vim_notify = true })
			return
		end
		notify.success(message, { timeout = 1200 })
		render(buf)
	end

	local tabpage = vim.api.nvim_get_current_tabpage()
	require("atlas.pulls.diff.ui.annotations").open(tabpage, {}, file.path, items, function(action, item, close)
		local note = item.note
		if not note then
			return
		end
		close()

		if action == "edit_comment" then
			require("atlas.pulls.notes.ui.editor").edit(shown.target, note, function(updated, err)
				finish("Note updated", updated, err)
			end)
		elseif action == "toggle_resolved" then
			finish("Note resolved", notes.update(shown.target, note.id, { resolved = true }))
		elseif action == "delete_comment" then
			vim.ui.input({ prompt = "Delete note? [y/N]: " }, function(input)
				local answer = vim.trim(input or ""):lower()
				if answer == "y" or answer == "yes" then
					finish("Note deleted", notes.delete(shown.target, note.id))
				end
			end)
		end
	end)
	return true
end

function M.setup()
	local group = vim.api.nvim_create_augroup("AtlasBufferNotes", { clear = true })
	vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost", "FileChangedShellPost" }, {
		group = group,
		callback = function(event)
			render(event.buf)
		end,
	})

	vim.api.nvim_create_autocmd("TabEnter", {
		group = group,
		callback = function()
			for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
				render(vim.api.nvim_win_get_buf(win))
			end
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

	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_loaded(buf) then
			render(buf)
		end
	end
end

return M
