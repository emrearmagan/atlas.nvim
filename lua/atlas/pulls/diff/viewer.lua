local events = require("atlas.core.events")
local git_diff = require("atlas.core.git.diff")
local logger = require("atlas.core.logger")
local notify = require("atlas.core.notify")
local actions = require("atlas.pulls.diff.actions")
local atlas = require("atlas.pulls.diff.atlas")
local edits = require("atlas.pulls.diff.edits")
local keymaps = require("atlas.pulls.diff.keymaps")
local suggestions = require("atlas.pulls.diff.suggestions")
local annotations = require("atlas.pulls.diff.ui.annotations")
local commits = require("atlas.pulls.diff.ui.commits")
local diff_statusline = require("atlas.pulls.diff.ui.statusline")
local explorer = require("atlas.pulls.diff.ui.explorer")
local review_panel = require("atlas.pulls.diff.ui.review_panel")
local winbar = require("atlas.pulls.diff.ui.winbar")
local watcher = require("atlas.pulls.diff.watcher")
local diff_worktree = require("atlas.pulls.diff.worktree")
local virtual_lines = require("atlas.ui.components.virtual_lines")
local picker = require("atlas.ui.picker")
local picker_format = require("atlas.ui.picker.format")
local prompt = require("atlas.ui.prompt")
local statusline = require("atlas.ui.statusline")

-- Those are the only supported renderer for now. Other commands will simply just open the diff with no built-in stuff.
local renderers = {
	AtlasDiff = "atlas.pulls.diff.atlas",
	CodeDiff = "atlas.pulls.diff.codediff",
	DiffviewOpen = "atlas.pulls.diff.diffview",
}

---@class AtlasDiffSelection
---@field file AtlasDiffFile
---@field side "LEFT"|"RIGHT"
---@field first integer
---@field last integer
---@field source_lines string[] All file lines on the selected side.
---@field inline PullsInlineCommentPosition

---@class AtlasDiffRenderer
---@field tabpage integer
---@field session AtlasDiffSessionInternal
---@field options AtlasPullsDiffConfig
---@field on_file fun(file: AtlasDiffFile|nil)
---@field current_file AtlasDiffFile|nil
---@field left { buf: integer, win?: integer }
---@field right { buf: integer, win: integer }
---@field annotations table<integer, table<integer, AtlasDiffAnnotation[]>> Stores comment/note annotations by buffer and line.
---@field expanded_threads table<string, boolean>
---@field show_file fun(self: AtlasDiffRenderer, file: AtlasDiffFile, on_done: fun(err?: string))
---@field redraw fun(self: AtlasDiffRenderer)
---@field clear fun(self: AtlasDiffRenderer)
---@field get_selection fun(self: AtlasDiffRenderer): AtlasDiffSelection|nil, string|nil
---@field navigate_annotation fun(self: AtlasDiffRenderer, direction: 1|-1, kind: AtlasDiffAnnotationKind, from_edge?: boolean): boolean
---@field resize fun(self: AtlasDiffRenderer)
---@field toggle_overlay (fun(self: AtlasDiffRenderer))|nil Diffview always shows two panes, so it has none.
---@field setup_keymaps fun(self: AtlasDiffRenderer, viewer: AtlasDiffViewer, groups: AtlasDiffKeymapGroup[])
---@field dispose fun(self: AtlasDiffRenderer)

---@class AtlasDiffViewer
---@field id string|nil
---@field session AtlasDiffSessionInternal
---@field options AtlasPullsDiffConfig
---@field renderer AtlasDiffRenderer
---@field explorer AtlasDiffExplorer
---@field commits AtlasDiffCommits
---@field review_panel AtlasDiffReviewPanel
---@field statusline AtlasStatusline
---@field group integer|nil
---@field watcher AtlasDiffWatcher|nil
local Viewer = {}
Viewer.__index = Viewer

---@type table<integer, AtlasDiffViewer>
local viewers = {}

---@param tabpage integer
---@return AtlasDiffViewer|nil
function Viewer.find(tabpage)
	return viewers[tabpage]
end

---@param viewer AtlasDiffViewer
---@param name string
---@param reason string|nil
local function emit_event(viewer, name, reason)
	local session = viewer.session
	local file = viewer.renderer.current_file
	events.emit(name, {
		session_id = viewer.id,
		viewer = renderers[viewer.options.open_cmd]:match("[^.]+$"),
		tabpage = viewer.renderer.tabpage,
		root = session.range.root,
		base_revision = session.range.base_revision,
		head_revision = session.range.head_revision,
		path = file and file.path,
		status = file and file.status,
		reason = reason,
	})
end

local function close_tab(tabpage)
	if #vim.api.nvim_list_tabpages() == 1 then
		vim.cmd.tabnew()
		vim.wo.statusline = vim.go.statusline
	end

	vim.cmd.tabclose({ range = { vim.api.nvim_tabpage_get_number(tabpage) } })
end

---@param session AtlasDiffSessionInternal
---@param command string
---@return boolean, string|nil
local function open_command(session, command)
	vim.cmd.tabnew()
	local tabpage = vim.api.nvim_get_current_tabpage()

	local opened, err = pcall(function()
		vim.bo.bufhidden = "wipe"
		vim.bo.buflisted = false
		vim.wo.statusline = vim.go.statusline
		vim.wo.statuscolumn = vim.go.statuscolumn
		vim.wo.winbar = vim.go.winbar

		vim.cmd.tcd(vim.fn.fnameescape(session:root()))
		local range = session.range
		vim.api.nvim_cmd({
			cmd = command,
			args = {
				range.head_revision and (range.base_revision .. "..." .. range.head_revision) or range.base_revision,
			},
		}, {})
	end)

	if not opened or vim.api.nvim_get_current_tabpage() ~= tabpage then
		if vim.api.nvim_tabpage_is_valid(tabpage) then
			close_tab(tabpage)
		end
	end

	if not opened then
		return false, err
	end

	session:close()
	return true
end

function Viewer:quit()
	local root = self.session.worktree_root
	if not root or not diff_worktree.has_edits(root) then
		self:close("user_close", true)
		return
	end
	prompt.confirm("Discard your edits?", function()
		self:close("user_close", true)
	end, function()
		self:close("user_close")
	end)
end

---@param reason string|nil
---@param discard boolean|nil
function Viewer:close(reason, discard)
	if self.session.closed then
		return
	end

	if self.group then
		vim.api.nvim_del_augroup_by_id(self.group)
	end
	if self.watcher then
		self.watcher:dispose()
	end

	viewers[self.renderer.tabpage] = nil
	annotations.close(self.renderer.tabpage)
	self.statusline:dispose()
	if vim.api.nvim_tabpage_is_valid(self.renderer.tabpage) then
		close_tab(self.renderer.tabpage)
	end
	self.renderer:dispose()

	if self.commits then
		self.commits:dispose()
	end
	if self.review_panel then
		self.review_panel:dispose()
	end
	if self.explorer then
		self.explorer:dispose()
	end

	self.session:close(discard)

	if not self.id then
		return
	end

	emit_event(self, "AtlasDiffClosed", reason or "viewer_closed")

	local buf = vim.api.nvim_get_current_buf()
	if
		reason == "user_close"
		and #vim.api.nvim_list_tabpages() == 1
		and vim.api.nvim_buf_get_name(buf) == ""
		and vim.bo[buf].buftype == ""
		and not vim.bo[buf].modified
	then
		vim.cmd.qall({ mods = { confirm = true } })
	end
end

---@param viewer AtlasDiffViewer
---@param file AtlasDiffFile|nil Nil shows the empty state.
---@param focus boolean|nil
---@param on_done (fun())|nil
local function select_file(viewer, file, focus, on_done)
	local session = viewer.session
	if session.closed then
		return
	end
	if not file then
		viewer.renderer:clear()
		return
	end

	local function shown()
		if focus and vim.api.nvim_get_current_win() == viewer.explorer.win then
			vim.api.nvim_set_current_win(viewer.renderer.right.win)
		end
		if on_done then
			on_done()
		end
	end

	viewer.explorer:reveal(file)
	if file == viewer.renderer.current_file then
		shown()
		return
	end

	viewer.renderer:show_file(file, function(err)
		if err then
			logger.logerror("diff.show_file failed", {
				command = viewer.options.open_cmd,
				root = session.range.root,
				base = session.range.base_revision,
				head = session.range.head_revision,
				path = file.path,
				error = err,
			})
			notify.error("Unable to open " .. file.path .. "\n\n" .. err, { vim_notify = true })
			viewer.explorer:reveal(viewer.renderer.current_file)
			return
		end

		shown()
	end)
end

---@param viewer AtlasDiffViewer
local function update_panels(viewer)
	local session = viewer.session
	local review_context = not session:shown_commits() and session.review_context or nil
	viewer.explorer:update(review_context, session.review, session.notes and session.notes.items)
	viewer.review_panel:render()
	viewer.statusline:redraw()
end

---@param viewer AtlasDiffViewer
local function update_review(viewer)
	viewer.renderer:redraw()
	update_panels(viewer)
end

function Viewer:show_details()
	local file = self.renderer.current_file
	local items = annotations.at_cursor(self.renderer)
	if not file or not items then
		notify.warn("No comments on this line")
		return
	end

	annotations.open(
		self.renderer.tabpage,
		{
			provider = self.session.provider,
			pr = self.session.source.pr,
			editable = self.session:head_worktree() ~= nil,
		},
		file.path,
		items,
		function(action, target, on_submit)
			---@type AtlasDiffActionContext
			local context = {
				session = self.session,
				comment = target.comment,
				note = target.note,
				pending = target.pending,
				on_submit = on_submit,
			}
			self:run_action(action, context)
		end
	)
end

---@param direction 1|-1
---@param unreviewed_only boolean|nil
function Viewer:navigate_file(direction, unreviewed_only)
	local files = self.explorer.files
	if #files == 0 then
		return
	end

	local position = self.explorer:current_index() or 1
	local steps = unreviewed_only and #files - 1 or 1
	local reviewed_files = self.explorer.reviewed_files or {}

	for offset = 1, steps do
		local file = files[((position - 1 + direction * offset) % #files) + 1]
		if not unreviewed_only or not reviewed_files[file.path] then
			select_file(self, file)
			return
		end
	end

	notify.info("No other unreviewed files")
end

---@param direction 1|-1
---@param kind AtlasDiffAnnotationKind
function Viewer:navigate_annotation(direction, kind)
	if self.renderer:navigate_annotation(direction, kind) then
		return
	end

	local files = self.explorer.files
	local index = direction == 1 and 0 or 1
	for position, file in ipairs(files) do
		if file == self.renderer.current_file then
			index = position
			break
		end
	end

	for offset = 1, #files do
		local file = files[((index - 1 + direction * offset) % #files) + 1]
		local items = annotations.for_file(self.session, file)
		if vim.iter(items):any(function(item)
			return annotations.is_kind(item, kind)
		end) then
			vim.cmd("normal! m'")
			select_file(self, file, nil, function()
				self.renderer:navigate_annotation(direction, kind, true)
			end)
			return
		end
	end
end

---@param viewer AtlasDiffViewer
---@return AtlasDiffFile|nil
local function current_file(viewer)
	if vim.api.nvim_get_current_buf() == viewer.explorer.buf then
		return viewer.explorer:current_file()
	end
	return viewer.renderer.current_file
end

---@param session AtlasDiffSession
---@return AtlasDiffFile[]
local function explorer_files(session)
	return vim.list_extend(vim.list_slice(session.files), session.edits)
end

---@param viewer AtlasDiffViewer
---@param file AtlasDiffFile|nil
---@return AtlasDiffFile|nil
local function reloaded_file(viewer, file)
	if not file then
		return nil
	end
	return vim.iter(file.edited and viewer.session.edits or viewer.session.files):find(function(item)
		---@cast item AtlasDiffFile
		return item.path == file.path and item.staged == file.staged and item.edited == file.edited
	end)
end

---@param on_done (fun())|nil
function Viewer:reload_files(on_done)
	-- A shown commit doesn't change.
	if self.session:shown_commits() then
		return
	end

	local shown = self.renderer.current_file
	self.session:reload_files(function()
		self.explorer:set_files(explorer_files(self.session))
		self.commits:set_items(self.session.commits)
		self.commits:resize(self.explorer.win)

		local file = reloaded_file(self, shown)
		local views = {}
		if file then
			for _, pane in ipairs({ self.renderer.left, self.renderer.right }) do
				if pane.win then
					views[pane.win] = vim.api.nvim_win_call(pane.win, vim.fn.winsaveview)
				end
			end
		end

		select_file(self, file or self.explorer.files[1], false, function()
			for win, view in pairs(views) do
				if vim.api.nvim_win_is_valid(win) then
					vim.api.nvim_win_call(win, function()
						vim.fn.winrestview(view)
					end)
				end
			end
		end)
		if on_done then
			on_done()
		end
	end)
end

---@param session AtlasDiffSessionInternal
---@param file AtlasDiffFile
---@return boolean
local function discardable(session, file)
	if session.source.kind == "worktree" and not session.source.base then
		return not file.staged and not session:shown_commits()
	end
	return file.edited == true
end

---@param viewer AtlasDiffViewer
---@param rows table[] The explorer rows from before the change.
---@param files AtlasDiffFile[] The changed files.
local function show_next_file(viewer, rows, files)
	local section
	for _, row in ipairs(rows) do
		if row.file and vim.tbl_contains(files, row.file) then
			section = row.section
			break
		end
	end

	local previous, next_file, passed
	for _, row in ipairs(rows) do
		if row.file and row.section == section and row.file.status ~= "unchanged" then
			if vim.tbl_contains(files, row.file) then
				passed = true
			elseif passed then
				next_file = next_file or row.file
			else
				previous = row.file
			end
		end
	end

	viewer.explorer:set_files(explorer_files(viewer.session))
	select_file(viewer, reloaded_file(viewer, next_file or previous) or viewer.explorer.files[1])
end

function Viewer:toggle_file_reviewed()
	local session = self.session
	if not session.review_context then
		return
	end
	local reviewed_files = session.review_context.reviewed_files
	-- NOTE: Reviewed marks belong to the whole PR, so a single commit can't set them for now. We could allow it when no
	-- later commit changes the file and every earlier commit that did was already seen, since then you've looked at
	-- its whole PR diff. Also we would probably need a least to track all reviewed files for each individual commit ?
	-- So coming back to a commit still shows them as reviewed ?
	if session:shown_commits() then
		notify.info("Can't mark files reviewed at the commit level")
		return
	end

	local files = {}
	if vim.api.nvim_get_current_buf() == self.explorer.buf then
		files = self.explorer:files_under_cursor()
	end
	local file = current_file(self)
	if #files == 0 and file and file.status ~= "unchanged" then
		files = { file }
	end
	files = vim.tbl_filter(function(item)
		return not item.edited
	end, files)
	if #files == 0 then
		return
	end

	local rows = self.explorer.rows
	session:set_reviewed(files, not reviewed_files[files[1].path])
	update_panels(self)
	show_next_file(self, rows, files)
end

function Viewer:toggle_file_staged()
	if self.session:shown_commits() then
		notify.info("Only uncommitted changes can be staged")
		return
	end

	local files = {}
	if vim.api.nvim_get_current_buf() == self.explorer.buf then
		files = self.explorer:files_under_cursor()
	end
	local file = current_file(self)
	if #files == 0 and file and file.status ~= "unchanged" then
		files = { file }
	end
	if #files == 0 then
		return
	end

	local rows = self.explorer.rows
	self.session:set_staged(files, not files[1].staged, function()
		show_next_file(self, rows, files)
	end)
end

function Viewer:discard_changes()
	local files = self.explorer:files_under_cursor()
	local file = self.explorer:current_file()
	if #files == 0 and file and file.status ~= "unchanged" then
		files = { file }
	end
	if #files == 0 then
		return
	end
	if not discardable(self.session, files[1]) then
		notify.info("Only unstaged changes can be discarded")
		return
	end

	local name = #files == 1 and files[1].path or #files .. " files"
	local action = #files == 1 and files[1].status == "added" and "Delete " or "Discard changes to "
	prompt.confirm(action .. name .. "?", function()
		local rows = self.explorer.rows
		self.session:discard_changes(files, function()
			show_next_file(self, rows, files)
		end)
	end)
end

---@param list AtlasDiffSuggestion[]
function Viewer:apply_suggestions(list)
	local root = self.session:head_worktree()
	if not root then
		return
	end

	diff_worktree.save(root)
	self:reload_files(function()
		local hunks = self.session.hunks
		suggestions.apply(root, hunks and hunks.head or {}, list)
		self:reload_files()
	end)
end

function Viewer:commit_changes()
	local root = self.session.worktree_root
	if not root then
		return
	end
	if self.session:shown_commits() then
		notify.info("No edits yet")
		return
	end

	diff_worktree.save(root)
	self:reload_files(function()
		edits.commit(self.session, function(sha)
			self:reload(sha)
		end)
	end)
end

-- One edit after another, closing the editor stops.
---@param at { path: string, line: integer }|nil Only the edit at this line.
---@param pending boolean
function Viewer:suggest_changes(at, pending)
	local root = self.session.worktree_root
	if not root then
		return
	end
	if self.session:shown_commits() then
		notify.info("No edits yet")
		return
	end

	diff_worktree.save(root)
	self:reload_files(function()
		edits.suggestions(self.session, at, function(items)
			local item = items[1]
			if not item then
				notify.info(#self.session.edits > 0 and "Some edits couldn't be suggested" or "No edits to suggest")
				return
			end
			self:run_action("add_comment", {
				session = self.session,
				selection = item.selection,
				pending = pending,
				suggestion = true,
			}, function()
				edits.discard_edit(self.session, item, function()
					if not at then
						self:suggest_changes(nil, pending)
					end
				end)
			end)
		end)
	end)
end

function Viewer:find_file()
	local root = self.session.range.root
	local items, index_of = {}, {}
	for _, file in ipairs(self.explorer.files) do
		if not index_of[file.path] then
			items[#items + 1] = file
			index_of[file.path] = #items
		end
	end
	local current = self.explorer.files[self.explorer:current_index() or 0]

	picker.select_with_preview({
		title = "Find file",
		items = items,
		initial_index = current and index_of[current.path],
		key = function(file)
			return file.path
		end,
		format_item = function(file)
			local mark = explorer.status_marker(file.status)
			local text, chunks = picker_format.file(file.path)
			return mark[1] .. " " .. text, vim.list_extend({ mark, { " " } }, chunks)
		end,
		preview_wo = { wrap = false },
		preview_item = function(file, done)
			if file.binary then
				done({ lines = { "Binary file" } })
				return
			end

			local blob = file.status == "deleted" and file.old_blob or file.new_blob
			return git_diff.read_blob(root, blob, file.path, function(content, err)
				if not content then
					done({ lines = { err } })
					return
				end
				done(picker_format.code(vim.split(content, "\n", { plain = true }), file.path))
			end)
		end,
		on_select = function(file)
			if file then
				select_file(self, file)
			end
		end,
	})
end

---@param viewer AtlasDiffViewer
local function resize(viewer)
	-- Closing the whole tab also queues the review panel's resize callback.
	if not vim.api.nvim_win_is_valid(viewer.renderer.right.win) then
		return
	end

	viewer.explorer:resize()
	viewer.commits:resize(viewer.explorer.win)
	viewer.renderer:resize()
end

function Viewer:focus_explorer()
	if not self.explorer.win then
		local win = self.explorer:toggle()
		self.statusline:attach(win)
		resize(self)
	end

	vim.api.nvim_set_current_win(self.explorer.win)
end

function Viewer:toggle_all_files()
	-- Diffview only opens the files in its own list.
	if self.options.open_cmd == "DiffviewOpen" then
		notify.info("Showing all files needs AtlasDiff or CodeDiff")
		return
	end

	self.explorer:toggle_all_files()
	if not self.explorer.show_all_files or self.explorer.all_files then
		return
	end

	local range = self.session.full_range
	git_diff.list_files(range.root, range.head_revision, function(files, err)
		if self.session.closed then
			return
		end
		if not files then
			notify.error("Unable to list the repo files\n\n" .. tostring(err))
			return
		end
		self.explorer:set_all_files(files)
	end)
end

function Viewer:toggle_explorer()
	if self.explorer.win then
		self.commits:close()
	end

	local win = self.explorer:toggle()
	if win then
		self.statusline:attach(win)
		if self.commits.shown then
			local commits_win = self.commits:open(win)
			self.statusline:attach(commits_win)
		end
	end
	resize(self)
end

---@param viewer AtlasDiffViewer
---@return integer|nil win
local function open_commits(viewer)
	if not viewer.explorer.win and #viewer.commits.items > 0 then
		local win = viewer.explorer:toggle()
		viewer.statusline:attach(win)
		resize(viewer)
	end

	local win, err = viewer.commits:open(viewer.explorer.win)
	if not win then
		---@cast err string
		notify.info(err)
		return nil
	end

	viewer.commits.shown = true
	viewer.statusline:attach(win)
	return win
end

function Viewer:toggle_commits()
	if self.commits.win then
		self.commits.shown = false
		self.commits:close()
		return
	end

	local win = open_commits(self)
	if win then
		vim.api.nvim_set_current_win(win)
	end
end

function Viewer:toggle_review_panel()
	local panel = self.review_panel
	if panel.win then
		panel:close()
		return
	end

	local win = panel:open()
	self.statusline:attach(win)
	vim.api.nvim_set_current_win(win)
end

---@param viewer AtlasDiffViewer
---@param entry AtlasDiffReviewPanelRow
---@param focus boolean
local function open_review_item(viewer, entry, focus)
	local comment = entry.thread_root or entry.comment
	local position = comment and (comment.file or comment.inline)
	local path = entry.note and entry.note.file_path or position and position.path
	if not path then
		return
	end

	local file = vim.iter(viewer.session.files):find(function(item)
		return item.path == path or item.old_path == path
	end)
	if not file then
		notify.info("File is not in this diff")
		return
	end

	select_file(viewer, file, false, function()
		if focus then
			vim.api.nvim_set_current_win(viewer.renderer.right.win)
		end
		if not annotations.jump(viewer.renderer, { comment = comment, note = entry.note }, focus) then
			notify.info((entry.note and "Note" or "Comment") .. " is not in this diff")
		end
	end)
end

---@param viewer AtlasDiffViewer
local function setup_autocmds(viewer)
	local renderer = viewer.renderer
	viewer.group = vim.api.nvim_create_augroup("AtlasDiff" .. renderer.tabpage, { clear = true })

	vim.api.nvim_create_autocmd({ "LspAttach", "LspDetach" }, {
		group = viewer.group,
		-- Let Neovim finish updating the buffer's attached clients.
		callback = vim.schedule_wrap(function(event)
			if not viewer.session.closed and event.buf == renderer.right.buf then
				viewer.statusline:redraw()
			end
		end),
	})

	vim.api.nvim_create_autocmd("VimResized", {
		group = viewer.group,
		callback = function()
			viewer.review_panel:resize()
			resize(viewer)
		end,
	})

	-- Scrolling back up stops at line 1 and hides the file comments above it, so bring them back.
	vim.api.nvim_create_autocmd("WinScrolled", {
		group = viewer.group,
		callback = function()
			for _, pane in ipairs({ renderer.left, renderer.right }) do
				local scrolled = pane.win and vim.v.event[tostring(pane.win)]
				if scrolled and scrolled.topline < 0 and vim.api.nvim_win_is_valid(pane.win) then
					virtual_lines.show_above_first_line(pane.win)
				end
			end
		end,
	})

	vim.api.nvim_create_autocmd("TabClosed", {
		group = viewer.group,
		callback = function()
			if not vim.api.nvim_tabpage_is_valid(renderer.tabpage) then
				viewer:close("tab_closed")
			end
		end,
	})

	vim.api.nvim_create_autocmd("WinClosed", {
		group = viewer.group,
		callback = vim.schedule_wrap(function(event)
			local win = tonumber(event.match)
			if win == renderer.right.win or win == renderer.left.win then
				viewer:close("window_closed")
				return
			end
			if not viewer.explorer.win and viewer.commits.win then
				viewer.commits:close()
			end
		end),
	})
end

---@param head string|nil Wait until the PR is at this commit.
function Viewer:reload(head)
	require("atlas.pulls.diff").reopen(self.session, head)
	self:close("refresh")
end

---@param id AtlasReviewActionId
---@param context AtlasDiffActionContext|nil
---@param on_done fun()|nil
function Viewer:run_action(id, context, on_done)
	context = context or { session = self.session }
	context.viewer = self
	actions.dispatch(id, context, function()
		update_review(self)
		if on_done then
			on_done()
		end
	end)
end

---@param callback fun(context: AtlasPullActionContext, done: fun(result: PullsActionResult|nil, err: string|nil)): any
---@return any
function Viewer:run_custom(callback)
	return actions.run_custom(callback, { session = self.session }, function()
		update_review(self)
	end)
end

function Viewer:toggle_comments()
	local options = self.options
	options.comment_display = options.comment_display == "virtual_lines" and "virtual_text" or "virtual_lines"
	self.renderer:redraw()
end

---@param all boolean|nil
---@return boolean toggled
function Viewer:toggle_threads(all)
	if not annotations.toggle_threads(self.renderer, all) then
		return false
	end

	self.renderer:redraw()
	return true
end

---@param pending boolean
---@param suggestion boolean|nil
function Viewer:add_comment(pending, suggestion)
	local file = current_file(self)
	if file and file.edited then
		notify.info("Can't comment on your edits")
		return
	end
	if vim.api.nvim_get_current_buf() == self.explorer.buf then
		if file then
			self:run_action("add_comment", { session = self.session, file = file, pending = pending })
		end
		return
	end

	local line = vim.api.nvim_win_get_cursor(0)[1]
	if suggestion and file and edits.edit_at(self.session, file.path, line) then
		self:suggest_changes({ path = file.path, line = line }, pending)
		return
	end

	local selection, err = self.renderer:get_selection()
	if not selection then
		if err then
			notify.info(err)
		end
		return
	end

	self:run_action("add_comment", {
		session = self.session,
		selection = selection,
		pending = pending,
		suggestion = suggestion,
	})
end

function Viewer:add_note()
	local file = current_file(self)
	if file and file.edited then
		notify.info("Can't add notes to your edits")
		return
	end
	if vim.api.nvim_get_current_buf() == self.explorer.buf then
		if file then
			self:run_action("add_note", { session = self.session, file = file })
		end
		return
	end

	local selection, err = self.renderer:get_selection()
	if not selection then
		if err then
			notify.info(err)
		end
		return
	end

	self:run_action("add_note", { session = self.session, selection = selection })
end

function Viewer:open_in_browser()
	local annotation = vim.iter(annotations.at_cursor(self.renderer) or {}):find(function(item)
		local url = item.thread and item.thread.comment.url
		return url ~= nil and url ~= ""
	end)
	self:run_action("open_in_browser", { session = self.session, comment = annotation and annotation.thread.comment })
end

function Viewer:open_file()
	local file = current_file(self)
	if not file then
		return
	end

	local path = vim.fs.joinpath(self.session.range.root, file.path)
	if vim.fn.filereadable(path) ~= 1 then
		notify.warn("File not found")
		return
	end

	local win = vim.api.nvim_get_current_win()
	local cursor
	if win == self.renderer.right.win or win == self.renderer.left.win then
		cursor = vim.api.nvim_win_get_cursor(win)
	end

	vim.cmd.tabedit({ args = { path } })
	if cursor then
		cursor[1] = math.min(cursor[1], vim.api.nvim_buf_line_count(0))
		vim.api.nvim_win_set_cursor(0, cursor)
	end
	local options = vim.wo[0][0]
	options.statusline = vim.go.statusline
	options.winbar = vim.go.winbar
	options.winhighlight = vim.go.winhighlight
end

---@param from AtlasGitCommit|nil
---@param to AtlasGitCommit|nil
function Viewer:show_commits(from, to)
	local session = self.session
	local shown = session:shown_commits() or {}
	if shown[#shown] == from and shown[1] == to then
		return
	end

	-- Diffview fixes its revisions when the view is built, so supporting this here would mean
	-- recreating the whole Diffview view. Can't be bothered yet tho..
	if self.options.open_cmd == "DiffviewOpen" then
		notify.info("Showing a single commit needs AtlasDiff or CodeDiff")
		return
	end

	session:show_commits(from, to, function()
		self.commits:set_active(session:shown_commits())
		self.explorer:set_files(explorer_files(session))
		update_panels(self)
		select_file(self, self.explorer.files[1])
	end)
end

---@param direction 1|-1
function Viewer:step_commit(direction)
	local session = self.session
	if #session.commits == 0 then
		notify.info("No commits available")
		return
	end

	local index = direction == 1 and #session.commits or 1
	local shown = session:shown_commits()
	if shown then
		local edge = direction == 1 and shown[1] or shown[#shown]
		for position, commit in ipairs(session.commits) do
			if commit == edge then
				index = position - direction
			end
		end
	end

	local commit = session.commits[index]
	if not self.commits.win then
		open_commits(self)
	end
	self:show_commits(commit, commit)
end

---@param session AtlasDiffSession
---@param options AtlasPullsDiffConfig
---@param err any
local function fallback(session, options, err)
	local command = options.open_cmd
	local pr = session.source.pr
	logger.logwarn("diff.open fallback", {
		command = command,
		provider = pr and pr.provider,
		repo = pr and pr.repo_full_name,
		pr_id = pr and pr.id,
		root = session.range.root,
		base = session.range.base_revision,
		head = session.range.head_revision,
		error = tostring(err),
	})
	notify.warn(command .. " failed to open. Opening Atlas instead.", { vim_notify = true })
	options.open_cmd = "AtlasDiff"
end

---@param renderer AtlasDiffRenderer
local function mark_panes(renderer)
	for _, pane in pairs({ renderer.left, renderer.right }) do
		if pane.win then
			vim.w[pane.win].atlas_diff = true
		end
	end
end

---@param viewer AtlasDiffViewer
---@param file AtlasDiffFile|nil
local function on_file(viewer, file)
	local changed = viewer.renderer.current_file ~= file
	viewer.renderer.current_file = file
	winbar.update(viewer.renderer)
	viewer.statusline:redraw()
	if viewer.explorer.selected ~= file then
		viewer.explorer:reveal(file)
	end

	keymaps.setup(viewer)
	mark_panes(viewer.renderer)
	for _, pane in pairs({ viewer.renderer.left, viewer.renderer.right }) do
		viewer.statusline:attach(pane.win)
	end

	if changed and viewer.id then
		emit_event(viewer, "AtlasDiffFileChanged")
	end
end

---@param viewer AtlasDiffViewer
---@param module string
local function open_renderer(viewer, module)
	local session = viewer.session
	local options = viewer.options
	local function file_changed(file)
		on_file(viewer, file)
	end

	local opened, renderer = pcall(function()
		return require(module).new(session, options, file_changed)
	end)
	if not opened then
		if options.open_cmd == "AtlasDiff" then
			error(renderer, 0)
		end

		fallback(session, options, renderer)
		renderer = atlas.new(session, options, file_changed)
	end

	viewer.renderer = renderer
	mark_panes(renderer)
end

---@param viewer AtlasDiffViewer
---@param initial { path?: string, line?: integer }
local function setup(viewer, initial)
	local session = viewer.session
	local options = viewer.options
	local renderer = viewer.renderer
	local explorer_options = options.explorer
	---@cast explorer_options AtlasPullsDiffExplorerConfig

	vim.cmd.tcd(vim.fn.fnameescape(session:root()))

	local commits_options = explorer_options.commits
	---@cast commits_options AtlasPullsDiffCommitsConfig
	viewer.commits = commits.new({
		items = session.commits,
		options = commits_options,
		kind = session.source.kind,
		all_label = session.source.kind == "worktree" and not session.source.base and "Uncommitted changes"
			or "All commits",
		mark_seen = session.source.kind ~= "worktree",
	})
	viewer.review_panel = review_panel.new(session, options.review_panel, {
		on_resize = function()
			resize(viewer)
		end,
		on_select = function(entry, focus)
			open_review_item(viewer, entry, focus)
		end,
		on_action = function(id, target)
			viewer:run_action(id, {
				session = session,
				comment = target.comment,
				note = target.note,
				review_entry = target.review_entry,
				pending = target.pending,
			})
		end,
	})
	viewer.explorer = explorer.new({
		files = explorer_files(session),
		options = explorer_options,
		review_context = session.review_context,
		review_data = session.review,
		notes = session.notes and session.notes.items,
		on_select = function(file, focus)
			select_file(viewer, file, focus)
		end,
	})

	if session.source.kind == "pr" and not options.review_panel.hidden then
		viewer.review_panel:open()
	end
	if viewer.commits.shown and viewer.explorer.win then
		viewer.commits:open(viewer.explorer.win)
	end
	resize(viewer)

	setup_autocmds(viewer)
	if session.source.kind == "worktree" or session.worktree_root then
		viewer.watcher = watcher.new(viewer)
	end
	keymaps.setup(viewer)

	for _, pane in pairs({ renderer.left, renderer.right, viewer.explorer, viewer.commits, viewer.review_panel }) do
		viewer.statusline:attach(pane.win)
	end

	local focus_win = explorer_options.initial_focus == "explorer" and viewer.explorer.win or renderer.right.win
	vim.api.nvim_set_current_win(focus_win)

	local file = vim.iter(viewer.explorer.files):find(function(item)
		---@cast item AtlasDiffFile
		return item.path == initial.path
	end)
	select_file(viewer, file or viewer.explorer.files[1], false, function()
		if file and initial.line then
			local win = renderer.right.win
			local last = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(win))
			vim.api.nvim_win_set_cursor(win, { math.min(initial.line, last), 0 })
		end
	end)
end

---@param session AtlasDiffSessionInternal
---@param options AtlasPullsDiffConfig
---@param initial? {
--- path?: string, -- File to show first, relative to the repository.
--- line?: integer, -- Line to put the cursor on in that file.
---}
function Viewer.open(session, options, initial)
	local module = renderers[options.open_cmd]
	if not module then
		local opened, err = open_command(session, options.open_cmd)
		if opened then
			return
		end

		fallback(session, options, err)
		module = renderers.AtlasDiff
	end

	local viewer = setmetatable({
		session = session,
		options = options,
	}, Viewer)
	viewer.statusline = statusline.new({
		layout = diff_statusline.layout(viewer),
		context = function(ctx)
			ctx.diff = session
			if session.source.kind == "pr" then
				ctx.pr = session.source.pr
			end
		end,
	})

	open_renderer(viewer, module)

	local opened, err = pcall(setup, viewer, initial or {})
	if not opened then
		viewer:close()
		error(err, 0)
	end

	viewer.id = events.new_id(renderers[options.open_cmd]:match("[^.]+$"))
	viewers[viewer.renderer.tabpage] = viewer
	emit_event(viewer, "AtlasDiffOpened")
	-- The first file may already be loaded during setup.
	if viewer.renderer.current_file then
		emit_event(viewer, "AtlasDiffFileChanged")
	end
end

return Viewer
