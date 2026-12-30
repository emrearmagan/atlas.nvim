local highlights = require("atlas.ui.highlights")
local signs = require("atlas.pulls.diff.ui.signs")

local M = {}
local namespace = vim.api.nvim_create_namespace("atlas.diff.inline")
local deleted_namespace = vim.api.nvim_create_namespace("atlas.diff.deleted")

local function highlight(buf, first, count, group)
	for line = first, first + count - 1 do
		vim.api.nvim_buf_set_extmark(buf, namespace, line - 1, 0, { line_hl_group = group, priority = 100 })
	end
end

local function fold_inline(win, hunks, line_count)
	local context = tonumber(vim.o.diffopt:match("context:(%d+)")) or 6
	vim.api.nvim_win_call(win, function()
		local options = vim.wo[0][0]
		options.foldlevel = 0
		options.foldminlines = 1

		local next_line = 1
		for _, hunk in ipairs(hunks) do
			local start, count = hunk.new_start, hunk.new_count
			if count == 0 then
				start = start + 1
				if context == 0 then
					-- Keep the anchor visible so deleted virtual lines don't disappear into a fold.
					start = math.min(start, line_count)
					count = 1
				end
			end

			local first = math.max(1, start - context)
			local last = math.min(line_count, start + count - 1 + context)
			if next_line < first then
				vim.cmd.fold({ range = { next_line, first - 1 } })
			end
			next_line = math.max(next_line, last + 1)
		end

		if next_line <= line_count then
			vim.cmd.fold({ range = { next_line, line_count } })
		end
	end)
end

---@param renderer AtlasDiffNativeRenderer
---@param document AtlasDiffDocument
local function render_inline(renderer, document)
	local buf = renderer.right.buf
	local file = document.file

	vim.api.nvim_win_call(renderer.right.win, function()
		local options = vim.wo[0][0]
		options.foldmethod = "manual"
		options.foldenable = false
		vim.cmd("normal! zE")
	end)
	vim.api.nvim_win_set_cursor(renderer.right.win, { 1, 0 })

	if document.binary then
		return
	end

	if file.status == "added" or file.status == "deleted" then
		renderer.inline_hunk_lines = { 1 }
		return
	end

	local line_count = vim.api.nvim_buf_line_count(buf)
	for _, hunk in ipairs(document.hunks) do
		local new_start, new_count = hunk.new_start, hunk.new_count
		local target = new_count > 0 and new_start or new_start + 1
		renderer.inline_hunk_lines[#renderer.inline_hunk_lines + 1] = math.min(target, line_count)
	end

	if #document.hunks > 0 then
		fold_inline(renderer.right.win, document.hunks, line_count)
	end
end

---@param renderer AtlasDiffNativeRenderer
---@param old_lines string[]
---@param hunks DiffHunk[]
---@param cards table<integer, [string, string|string[]][][]>
---@param previews table<integer, [string, string][]>
---@return integer
function M.deleted_lines(renderer, old_lines, hunks, cards, previews)
	local buf = renderer.right.buf
	vim.api.nvim_buf_clear_namespace(buf, deleted_namespace, 0, -1)
	if not renderer.options.overlay then
		return 0
	end

	local line_count = vim.api.nvim_buf_line_count(buf)
	local width = vim.api.nvim_win_get_width(renderer.right.win) - vim.fn.getwininfo(renderer.right.win)[1].textoff
	local topfill = 0

	for _, hunk in ipairs(hunks) do
		local old_start, old_count, new_start, new_count =
			hunk.old_start, hunk.old_count, hunk.new_start, hunk.new_count

		if old_count > 0 then
			local rows = {}
			for line = old_start, old_start + old_count - 1 do
				local chunks = { { old_lines[line], "DiffDelete" } }
				if previews[line] then
					vim.list_extend(chunks, previews[line])
				end

				-- Blank removed lines need a background too.
				local used = 0
				for _, chunk in ipairs(chunks) do
					used = used + vim.fn.strdisplaywidth(chunk[1], used)
				end

				chunks[#chunks + 1] = { string.rep(" ", math.max(0, width - used)), "DiffDelete" }
				rows[#rows + 1] = chunks

				if cards[line] then
					vim.list_extend(rows, cards[line])
				end
			end

			local anchor = new_count > 0 and new_start - 1 or new_start
			vim.api.nvim_buf_set_extmark(buf, deleted_namespace, math.min(anchor, line_count - 1), 0, {
				virt_lines = rows,
				virt_lines_above = anchor < line_count,
				virt_lines_overflow = vim.fn.has("nvim-0.11") == 1 and "scroll" or nil,
			})

			if anchor == 0 then
				topfill = topfill + #rows
			end
		end
	end

	return topfill
end

---@param renderer AtlasDiffNativeRenderer
local function render_side_by_side(renderer, binary)
	-- The bang also drops hidden buffers, like an earlier file's worktree buffer.
	vim.api.nvim_win_call(renderer.right.win, function()
		vim.cmd.diffoff({ bang = true })
	end)
	for _, pane in ipairs({ renderer.left, renderer.right }) do
		vim.api.nvim_win_call(pane.win, function()
			if not binary then
				vim.cmd.diffthis()
			end
			local options = vim.wo[0][0]
			options.foldenable = false
			options.foldminlines = 1
			options.wrap = false

			options.winhighlight = vim.go.winhighlight
			vim.opt_local.winhighlight:append("DiffDelete:Comment")
			if pane == renderer.left then
				vim.opt_local.winhighlight:append("DiffAdd:DiffDelete")
			end
			vim.api.nvim_win_set_cursor(pane.win, { 1, 0 })
		end)
	end

	if not binary then
		vim.api.nvim_win_call(renderer.right.win, function()
			vim.cmd.diffupdate()
			vim.cmd.syncbind()
		end)
	end
end

-- Marks the changes in the sign column while the overlay is off, and colors them while it's on.
---@param renderer AtlasDiffNativeRenderer
---@param document AtlasDiffDocument
function M.draw_changes(renderer, document)
	local buf, status = renderer.right.buf, document.file.status
	vim.api.nvim_buf_clear_namespace(renderer.left.buf, namespace, 0, -1)
	vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
	if renderer.left.win then
		-- Vim's diff mode colors side-by-side itself, so those colors get switched off instead.
		-- DiffDelete is left alone, it only colors the filler lines.
		local diff_groups = { "DiffAdd", "DiffChange", "DiffText" }
		for _, pane in ipairs({ renderer.left, renderer.right }) do
			highlights.show_in_window(pane.win, diff_groups, renderer.options.overlay)
		end
	end
	if document.binary then
		return
	end

	if not renderer.options.overlay then
		if renderer.left.win then
			signs.render(namespace, renderer.left.buf, "LEFT", document.hunks)
		end
		signs.render(namespace, buf, "RIGHT", document.hunks, status)
		return
	end
	if renderer.left.win then
		return
	end

	if status == "added" or status == "deleted" then
		local group = status == "added" and "DiffAdd" or "DiffDelete"
		highlight(buf, 1, vim.api.nvim_buf_line_count(buf), group)
		return
	end
	for _, hunk in ipairs(document.hunks) do
		highlight(buf, hunk.new_start, hunk.new_count, "DiffAdd")
	end
end

---@param renderer AtlasDiffNativeRenderer
---@param document AtlasDiffDocument
function M.compact(renderer, document)
	local hunks = renderer.left.win and document.split_hunks or document.hunks
	local compact = renderer.options.compact and #hunks > 0

	for _, pane in ipairs({ renderer.left, renderer.right }) do
		if pane.win then
			vim.api.nvim_win_call(pane.win, function()
				vim.wo.foldenable = compact
				if compact then
					vim.cmd("normal! zM")
				end
			end)
		end
	end
end

---@param renderer AtlasDiffNativeRenderer
---@param document AtlasDiffDocument
function M.render(renderer, document)
	renderer.inline_hunk_lines = {}
	M.clear(renderer.left.buf)
	M.clear(renderer.right.buf)

	if renderer.left.win then
		render_side_by_side(renderer, document.binary)
	else
		render_inline(renderer, document)
	end
	M.draw_changes(renderer, document)

	M.compact(renderer, document)

	-- Start at the first change in both layouts.
	local first = document.split_hunks[1]
	if renderer.left.win and first then
		for _, pane in ipairs({ renderer.left, renderer.right }) do
			local line, count = first.new_start, first.new_count
			if pane == renderer.left then
				line, count = first.old_start, first.old_count
			end
			if count == 0 then
				line = line + 1
			end
			line = math.min(line, vim.api.nvim_buf_line_count(pane.buf))
			vim.api.nvim_win_set_cursor(pane.win, { line, 0 })
		end
	elseif renderer.inline_hunk_lines[1] then
		vim.api.nvim_win_set_cursor(renderer.right.win, { renderer.inline_hunk_lines[1], 0 })
	end
end

---@param buf integer
function M.clear(buf)
	vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
	vim.api.nvim_buf_clear_namespace(buf, deleted_namespace, 0, -1)
end

---@param win integer
---@param text string
function M.message(win, text)
	local lines = {}
	for _ = 1, math.floor(vim.api.nvim_win_get_height(win) / 2) - 1 do
		lines[#lines + 1] = { { "" } }
	end
	local padding = math.max(0, math.floor((vim.api.nvim_win_get_width(win) - #text) / 2))
	lines[#lines + 1] = { { string.rep(" ", padding) .. text, "AtlasTextMuted" } }
	vim.api.nvim_buf_set_extmark(vim.api.nvim_win_get_buf(win), namespace, 0, 0, { virt_lines = lines })
end

return M
