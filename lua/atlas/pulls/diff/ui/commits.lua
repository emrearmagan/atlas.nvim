local notify = require("atlas.core.notify")
local info = require("atlas.ui.popups.info")
local picker_format = require("atlas.ui.picker.format")
local utils = require("atlas.ui.shared.utils")

---@class AtlasDiffCommits
---@field buf integer
---@field win integer|nil
---@field shown boolean
---@field items AtlasGitCommit[]
---@field all_label string The first row, which shows the whole diff.
---@field active table<string, boolean>|nil Hashes of the shown commits, nil while all commits are shown.
---@field seen table<string, boolean> Hashes of commits shown before.
---@field mark_seen boolean Marks commits shown before with a check.
---@field cursor_row integer
---@field height integer Percent of the explorer column.
---@field group integer
local Commits = {}
Commits.__index = Commits

local namespace = vim.api.nvim_create_namespace("atlas.diff.commits")

local function render(state)
	local view = vim.api.nvim_win_call(state.win, vim.fn.winsaveview)
	local width = vim.api.nvim_win_get_width(state.win)
	local all_marker = state.active and " " or "▸"
	local lines = { all_marker .. state.all_label }
	local highlights = { { 0, 0, #all_marker, "AtlasLogInfo" } }
	local selected = state.active and {} or { 0 }

	for _, commit in ipairs(state.items) do
		local active = state.active and state.active[commit.hash]
		if active then
			selected[#selected + 1] = #lines
		end
		local marker = active and "▸" or state.seen[commit.hash] and "✓" or " "
		local age = utils.relative_time(commit.date)
		local subject_width = math.max(1, width - vim.fn.strdisplaywidth(marker) - #age - 1)
		local subject = utils.truncate(vim.fn.strtrans(commit.message:match("[^\r\n]*")), subject_width)
		local line = marker .. subject .. string.rep(" ", subject_width - vim.fn.strdisplaywidth(subject) + 1)
		highlights[#highlights + 1] = { #lines, 0, #marker, active and "AtlasLogInfo" or "AtlasTextMuted" }
		highlights[#highlights + 1] = { #lines, #line, #line + #age, "AtlasTextMuted" }
		lines[#lines + 1] = line .. age
	end

	vim.wo[state.win][0].winbar = string.format("%%#AtlasLogInfo# Commits (%d)", #state.items)
	vim.bo[state.buf].modifiable = true
	vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
	vim.bo[state.buf].modifiable = false

	vim.api.nvim_buf_clear_namespace(state.buf, namespace, 0, -1)
	for _, highlight in ipairs(highlights) do
		vim.api.nvim_buf_set_extmark(state.buf, namespace, highlight[1], highlight[2], {
			end_col = highlight[3],
			hl_group = highlight[4],
		})
	end
	for _, row in ipairs(selected) do
		vim.api.nvim_buf_set_extmark(state.buf, namespace, row, 0, { line_hl_group = "Visual", priority = 90 })
	end

	view.lnum = state.cursor_row
	vim.api.nvim_win_call(state.win, function()
		vim.fn.winrestview(view)
		vim.fn.winline()
	end)
end

---@param state AtlasDiffCommits
---@return AtlasGitCommit|nil
local function current(state)
	local row = state.win and vim.api.nvim_win_get_cursor(state.win)[1] or state.cursor_row
	return state.items[row - 1]
end

---@param opts { items: AtlasGitCommit[], options: AtlasPullsDiffCommitsConfig, kind: AtlasDiffSourceKind, all_label: string, mark_seen: boolean }
---@return AtlasDiffCommits
function Commits.new(opts)
	local buf = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_buf_set_name(buf, string.format("Commits [%d]", vim.api.nvim_get_current_tabpage()))
	local hidden = opts.options.hidden
	if type(hidden) == "table" then
		hidden = vim.tbl_contains(hidden, opts.kind)
	end
	local state = setmetatable({
		buf = buf,
		shown = hidden ~= true and hidden ~= opts.kind,
		items = opts.items,
		all_label = opts.all_label,
		seen = {},
		mark_seen = opts.mark_seen,
		cursor_row = 2,
		height = opts.options.height,
		group = vim.api.nvim_create_augroup("AtlasDiffCommits" .. buf, { clear = true }),
	}, Commits)

	vim.bo[buf].bufhidden = "hide"
	vim.bo[buf].filetype = "atlas-ui.diff-commits"
	vim.bo[buf].modifiable = false

	vim.api.nvim_create_autocmd("CursorMoved", {
		group = state.group,
		buffer = buf,
		callback = function()
			state.cursor_row = vim.api.nvim_win_get_cursor(state.win)[1]
		end,
	})

	vim.api.nvim_create_autocmd("WinClosed", {
		group = state.group,
		callback = function(event)
			if tonumber(event.match) == state.win then
				info.close(state.win)
				state.win = nil
			end
		end,
	})

	vim.api.nvim_create_autocmd("WinResized", {
		group = state.group,
		callback = function()
			if state.win and vim.tbl_contains(vim.v.event.windows, state.win) then
				state.cursor_row = vim.api.nvim_win_get_cursor(state.win)[1]
				render(state)
			end
		end,
	})

	return state
end

---@param parent_win integer|nil
function Commits:resize(parent_win)
	if self.win and parent_win then
		local height = vim.api.nvim_win_get_height(parent_win) + vim.api.nvim_win_get_height(self.win) + 1
		vim.api.nvim_win_set_height(
			self.win,
			math.max(2, math.min(#self.items + 2, math.floor(height * self.height / 100)))
		)
	end
end

---@param parent_win integer
---@return integer|nil win
---@return string|nil err
function Commits:open(parent_win)
	if #self.items == 0 then
		return nil, "No commits available"
	end

	self.win = vim.api.nvim_open_win(self.buf, false, {
		split = "below",
		win = parent_win,
		height = math.max(
			2,
			math.min(#self.items + 2, math.floor(vim.api.nvim_win_get_height(parent_win) * self.height / 100))
		),
	})

	local options = vim.wo[self.win][0]
	options.winfixwidth = true
	options.winfixheight = true
	options.number = false
	options.relativenumber = false
	options.signcolumn = "no"
	options.statuscolumn = ""
	options.winhighlight = ""
	options.foldcolumn = "0"
	options.fillchars = "eob: "
	options.wrap = false
	options.cursorline = true
	options.cursorcolumn = false
	options.foldenable = false
	options.diff = false
	options.scrollbind = false
	options.cursorbind = false
	options.colorcolumn = ""
	options.list = false
	options.spell = false

	render(self)
	return self.win
end

function Commits:close()
	if self.win then
		self.cursor_row = vim.api.nvim_win_get_cursor(self.win)[1]
		vim.api.nvim_win_close(self.win, true)
	end
end

---@param items AtlasGitCommit[]
function Commits:set_items(items)
	self.items = items
	if self.win then
		render(self)
	end
end

---@param commits AtlasGitCommit[]|nil
function Commits:set_active(commits)
	self.active = nil
	if commits then
		self.active = {}
		for _, commit in ipairs(commits) do
			self.active[commit.hash] = true
			if self.mark_seen then
				self.seen[commit.hash] = true
			end
		end
	end
	if not self.win then
		return
	end

	render(self)
	if self.active and vim.api.nvim_get_current_win() ~= self.win then
		for index, item in ipairs(self.items) do
			if self.active[item.hash] then
				self.cursor_row = index + 1
				vim.api.nvim_win_set_cursor(self.win, { self.cursor_row, 0 })
				vim.api.nvim_win_call(self.win, vim.fn.winline)
				break
			end
		end
	end
end

---@return AtlasGitCommit|nil from
---@return AtlasGitCommit|nil to
function Commits:selection()
	local first = vim.api.nvim_win_get_cursor(0)[1]
	local last = first
	local mode = vim.fn.mode()
	if mode == "v" or mode == "V" or mode == "\22" then
		first = vim.fn.line("v")
		first, last = math.min(first, last), math.max(first, last)
		vim.cmd.normal({ args = { vim.keycode("<Esc>") }, bang = true })
	end

	if last < 2 then
		return nil, nil
	end
	return self.items[last - 1], self.items[math.max(first, 2) - 1]
end

function Commits:copy_hash()
	local commit = current(self)
	if not commit then
		return
	end

	vim.fn.setreg("+", commit.hash)
	notify.success("Copied commit SHA")
end

function Commits:show_details()
	info.toggle({
		source_win = self.win,
		content = function(line)
			local commit = self.items[line - 1]
			if commit then
				return picker_format.commit(commit)
			end
		end,
	})
end

function Commits:dispose()
	self:close()
	vim.api.nvim_del_augroup_by_id(self.group)

	if vim.api.nvim_buf_is_valid(self.buf) then
		vim.api.nvim_buf_delete(self.buf, { force = true })
	end
end

return Commits
