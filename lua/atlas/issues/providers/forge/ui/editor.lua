local M = {}

local form = require("atlas.ui.form")
local notify = require("atlas.core.notify")
local picker = require("atlas.ui.picker")
local prompt = require("atlas.ui.prompt")
local highlights = require("atlas.ui.highlights")
local icons = require("atlas.ui.shared.icons")
local request_scope = require("atlas.core.requests")

---@class ForgeIssueEditorOpts
---@field repo_slug string
---@field issue GiteaIssue|ForgejoIssue|nil
---@field details GiteaIssueDetails|ForgejoIssueDetails|nil
---@field on_done fun(result: ForgeIssueCreateResult|nil, err: string|nil)|nil

---@class ForgeIssueEditor
---@field open fun(repo_slug: string, on_done: fun(result: ForgeIssueCreateResult|nil, err: string|nil)|nil): AtlasForm
---@field edit fun(issue: GiteaIssue|ForgejoIssue, on_done: fun(result: ForgeIssueCreateResult|nil, err: string|nil)|nil): ForgeRequestHandle|nil

---@class ForgeIssueEditorFields
---@field repo_slug string
---@field labels (GiteaIssueLabel|ForgejoIssueLabel)[]
---@field assignees AtlasUser[]
---@field milestone GiteaIssueMilestone|ForgejoIssueMilestone|nil
---@field due_date string|nil

---@class ForgeIssueEditorState
---@field fields ForgeIssueEditorFields
---@field issue GiteaIssue|ForgejoIssue|nil
---@field api ForgeIssuesApi
---@field users AtlasUsersCapability
---@field initial table
---@field is_submitting boolean
---@field loading "assignees"|"labels"|"milestone"|nil
---@field closed boolean
---@field requests AtlasRequestScope
---@field on_done fun(result: ForgeIssueCreateResult|nil, err: string|nil)|nil

---@param values (GiteaIssueLabel|ForgejoIssueLabel)[]
---@return AtlasFormMetaField
local function labels_cell(values)
	if #values == 0 then
		return { key = "Labels:", value = "None", hl = "AtlasTextMuted" }
	end
	local pieces, spans = {}, {}
	local cursor = 0
	for _, label in ipairs(values) do
		local name = label.name
		if name ~= "" then
			if #pieces > 0 then
				table.insert(pieces, " ")
				cursor = cursor + 1
			end
			local chip = " " .. name .. " "
			table.insert(pieces, chip)
			table.insert(spans, {
				start_col = cursor,
				end_col = cursor + #chip,
				hl_group = highlights.chip(label.color),
			})
			cursor = cursor + #chip
		end
	end
	return { key = "Labels:", value = table.concat(pieces), spans = spans }
end

---@param state ForgeIssueEditorState
---@return AtlasFormMetaRow[]
local function meta_rows(state)
	local assignees = {}
	for _, user in ipairs(state.fields.assignees) do
		table.insert(assignees, "@" .. user.username)
	end
	local assignee_text = #assignees > 0 and table.concat(assignees, ", ") or "Unassigned"
	local milestone = state.fields.milestone and state.fields.milestone.title or "None"
	local due_date = state.fields.due_date or "None"
	local labels = labels_cell(state.fields.labels)
	labels.loading = state.loading == "labels"
	return {
		{
			{
				key = "Repo:",
				value = state.fields.repo_slug,
				hl = highlights.dynamic_for(state.fields.repo_slug:lower()),
			},
			{
				key = "Milestone:",
				value = milestone,
				hl = state.fields.milestone and "Normal" or "AtlasTextMuted",
				loading = state.loading == "milestone",
			},
		},
		{
			{
				key = "Assignees:",
				value = assignee_text,
				hl = #assignees > 0 and "Normal" or "AtlasTextMuted",
				loading = state.loading == "assignees",
			},
			{ key = "Due:", value = due_date, hl = state.fields.due_date and "AtlasTextWarning" or "AtlasTextMuted" },
		},
		{ labels },
	}
end

---@param state ForgeIssueEditorState
---@param result ForgeIssueCreateResult|nil
---@param err string|nil
local function complete(state, result, err)
	if state.on_done then
		state.on_done(result, err)
	end
end

---@param state ForgeIssueEditorState
---@param editor AtlasForm
---@param cancelled boolean|nil
local function close(state, editor, cancelled)
	if state.closed then
		return
	end
	state.closed = true
	state.requests.cancel()
	form.close(editor)
	if cancelled then
		complete(state, nil, nil)
	end
end

---@param fields ForgeIssueEditorFields
---@param content { title: string, body: string }
---@return table
local function values(fields, content)
	local labels, assignees = {}, {}
	for _, label in ipairs(fields.labels) do
		labels[#labels + 1] = label.id
	end
	for _, user in ipairs(fields.assignees) do
		assignees[#assignees + 1] = user.username
	end
	table.sort(labels)
	table.sort(assignees)
	return {
		title = vim.trim(content.title),
		body = content.body,
		labels = labels,
		assignees = assignees,
		milestone = fields.milestone and fields.milestone.id or false,
		due_date = fields.due_date or false,
	}
end

---@param state ForgeIssueEditorState
---@param editor AtlasForm
---@return boolean
local function is_modified(state, editor)
	return not vim.deep_equal(values(state.fields, form.get_content(editor)), state.initial)
end

---@param state ForgeIssueEditorState
---@param editor AtlasForm
local function confirm_close(state, editor)
	if state.closed or state.is_submitting then
		return
	end
	if not is_modified(state, editor) then
		close(state, editor, true)
		return
	end
	prompt.confirm("Discard issue changes?", function()
		if not state.closed and not state.is_submitting then
			close(state, editor, true)
		end
	end)
end

---@param state ForgeIssueEditorState
---@param editor AtlasForm
local function pick_assignees(state, editor)
	if state.closed or state.is_submitting or state.loading then
		return
	end
	state.loading = "assignees"
	editor.statusline:notify("loading", "Loading assignees...")
	form.render_meta(editor)
	state.requests.run(function(done)
		return state.users.get_assignable_users(state.fields.repo_slug, nil, done)
	end, function(items, err)
		state.loading = nil
		form.render_meta(editor)
		if state.is_submitting then
			return
		end
		if err or not items then
			editor.statusline:notify("error", err or "Failed to load assignees")
			return
		end
		editor.statusline:clear_notice()
		picker.multi_select({
			items = items,
			selected = state.fields.assignees,
			key = function(item)
				return item.username
			end,
			format_item = function(item)
				return string.format("%s %s (@%s)", icons.get("user"), item.name, item.username)
			end,
			title = "Assignees",
			on_done = function(selected)
				if state.closed or state.is_submitting then
					return
				end
				state.fields.assignees = selected
				form.render_meta(editor)
			end,
		})
	end)
end

---@param state ForgeIssueEditorState
---@param editor AtlasForm
local function pick_labels(state, editor)
	if state.closed or state.is_submitting or state.loading then
		return
	end
	state.loading = "labels"
	editor.statusline:notify("loading", "Loading labels...")
	form.render_meta(editor)
	state.requests.run(function(done)
		return state.api.list_labels(state.fields.repo_slug, done)
	end, function(items, err)
		state.loading = nil
		form.render_meta(editor)
		if state.is_submitting then
			return
		end
		if err or not items then
			editor.statusline:notify("error", err or "Failed to load labels")
			return
		end
		editor.statusline:clear_notice()
		picker.multi_select({
			items = items,
			selected = state.fields.labels,
			key = function(item)
				return tostring(item.id)
			end,
			format_item = function(item)
				return item.name
			end,
			title = "Labels",
			on_done = function(selected)
				if state.closed or state.is_submitting then
					return
				end
				state.fields.labels = selected
				form.render_meta(editor)
			end,
		})
	end)
end

---@param state ForgeIssueEditorState
---@param editor AtlasForm
local function pick_milestone(state, editor)
	if state.closed or state.is_submitting or state.loading then
		return
	end
	state.loading = "milestone"
	editor.statusline:notify("loading", "Loading milestones...")
	form.render_meta(editor)
	state.requests.run(function(done)
		return state.api.list_milestones(state.fields.repo_slug, done)
	end, function(items, err)
		state.loading = nil
		form.render_meta(editor)
		if state.is_submitting then
			return
		end
		if err or not items then
			editor.statusline:notify("error", err or "Failed to load milestones")
			return
		end
		editor.statusline:clear_notice()
		local choices = { { id = nil, title = "None" } }
		vim.list_extend(choices, items)
		picker.select({
			title = "Milestone",
			items = choices,
			format_item = function(item)
				return item.title
			end,
			on_select = function(choice)
				if not state.closed and not state.is_submitting and choice then
					state.fields.milestone = choice.id and choice or nil
					form.render_meta(editor)
				end
			end,
		})
	end)
end

---@param state ForgeIssueEditorState
---@param editor AtlasForm
local function pick_due_date(state, editor)
	if state.closed or state.is_submitting then
		return
	end
	vim.ui.input({
		prompt = "Due date (YYYY-MM-DD, empty to clear): ",
		default = state.fields.due_date or "",
	}, function(value)
		if state.closed or state.is_submitting or value == nil then
			return
		end
		value = vim.trim(value)
		if value ~= "" and not value:match("^%d%d%d%d%-%d%d%-%d%d$") then
			editor.statusline:notify("warn", "Due date must use YYYY-MM-DD", 1500)
			return
		end
		state.fields.due_date = value ~= "" and value or nil
		form.render_meta(editor)
	end)
end

---@param state ForgeIssueEditorState
---@param editor AtlasForm
---@param result ForgeIssueCreateResult
local function finish(state, editor, result)
	local editing = state.issue ~= nil
	close(state, editor)
	complete(state, result, nil)
	notify.info(editing and "Issue updated" or "Issue created", { timeout = 1200 })
end

---@param state ForgeIssueEditorState
---@param editor AtlasForm
local function submit(state, editor)
	if state.closed or state.is_submitting then
		return
	end
	local current = values(state.fields, form.get_content(editor))
	local title = current.title
	if title == "" then
		editor.statusline:notify("warn", "Title is required", 1500)
		return
	end
	if state.issue and not is_modified(state, editor) then
		close(state, editor, true)
		notify.info("No changes")
		return
	end
	local labels, assignees = current.labels, current.assignees
	local milestone = current.milestone or nil
	local due_date = state.fields.due_date and (state.fields.due_date .. "T00:00:00Z") or nil
	state.is_submitting = true
	vim.bo[editor.editor_buf].modifiable = false
	editor.statusline:notify("loading", state.issue and "Updating issue..." or "Creating issue...")

	local function failed(err)
		err = tostring(err or "Issue request failed")
		state.is_submitting = false
		if state.closed then
			complete(state, nil, err)
			notify.error(err)
			return
		end
		vim.bo[editor.editor_buf].modifiable = true
		editor.statusline:notify("error", err)
	end

	if not state.issue then
		state.api.create({
			repo_slug = state.fields.repo_slug,
			title = title,
			body = current.body,
			labels = labels,
			assignees = assignees,
			milestone = milestone,
			due_date = due_date,
		}, function(result, err)
			if err or not result then
				failed(err or "Invalid create issue response")
				return
			end
			finish(state, editor, result)
		end)
		return
	end

	state.api.update_issue(state.issue, {
		title = title,
		body = current.body,
		assignees = assignees,
		milestone = milestone or 0,
		due_date = due_date,
		unset_due_date = due_date == nil,
	}, function(updated, err)
		if err or not updated then
			failed(err or "Invalid update issue response")
			return
		end
		state.issue = updated
		local result = { key = updated.key }
		if vim.deep_equal(labels, state.initial.labels) then
			finish(state, editor, result)
			return
		end
		state.api.update_labels(state.issue, labels, function(ok, label_err)
			if not ok then
				failed(label_err or "Issue updated, but labels could not be updated")
				return
			end
			finish(state, editor, result)
		end)
	end)
end

---@param opts ForgeIssueEditorOpts
---@param service ForgeService
---@param api ForgeIssuesApi
local function open(opts, service, api)
	local labels, assignees, milestone, due_date, initial_body = {}, {}, nil, nil, ""
	if opts.details then
		labels = vim.deepcopy(opts.details.labels)
		assignees = vim.deepcopy(opts.details.assignees)
		milestone = vim.deepcopy(opts.details.milestone)
		initial_body = opts.details.description
		due_date = opts.details.due_date and opts.details.due_date:match("^%d%d%d%d%-%d%d%-%d%d") or nil
	end
	---@type ForgeIssueEditorFields
	local fields = {
		repo_slug = opts.repo_slug,
		labels = labels,
		assignees = assignees,
		milestone = milestone,
		due_date = due_date,
	}
	---@type ForgeIssueEditorState
	local state = {
		fields = fields,
		issue = opts.issue,
		api = api,
		users = service.users,
		initial = values(fields, {
			title = (opts.details and opts.details.title) or (opts.issue and opts.issue.title) or "",
			body = initial_body,
		}),
		is_submitting = false,
		closed = false,
		requests = request_scope.new(),
		on_done = opts.on_done,
	}

	local editor = form.open({
		header = opts.issue and string.format("Edit issue #%d", opts.issue.number) or "Create issue",
		initial_title = state.initial.title,
		is_modified = function(current)
			return is_modified(state, current)
		end,
		completion = {
			context = {
				provider = service.id,
				repository = opts.repo_slug,
				issue = opts.issue and { key = opts.issue.key },
			},
		},
		initial_body = initial_body,
		close = function(current)
			confirm_close(state, current)
		end,
		on_closed = function(current)
			close(state, current, not state.is_submitting)
		end,
		submit = function(current)
			submit(state, current)
		end,
		meta = function()
			return meta_rows(state)
		end,
		keymaps = {
			{
				keymap = "editor.assignees",
				action = function(current)
					pick_assignees(state, current)
				end,
			},
			{
				keymap = "editor.labels",
				action = function(current)
					pick_labels(state, current)
				end,
			},
			{
				keymap = "editor.milestone",
				action = function(current)
					pick_milestone(state, current)
				end,
			},
			{
				keymap = "editor.due_date",
				action = function(current)
					pick_due_date(state, current)
				end,
			},
		},
	})

	vim.schedule(function()
		if not state.closed and vim.api.nvim_get_current_buf() == editor.editor_buf then
			vim.cmd("startinsert!")
		end
	end)
	return editor
end

---@param service ForgeService
---@param api ForgeIssuesApi
---@return ForgeIssueEditor
function M.new(service, api)
	return {
		open = function(repo_slug, on_done)
			return open({ repo_slug = repo_slug, on_done = on_done }, service, api)
		end,
		edit = function(issue, on_done)
			notify.loading("Loading " .. issue.key .. "...")
			return api.get(issue, { force_refresh = true }, function(details, err)
				if not details then
					err = err or "Unable to load issue"
					notify.error(err)
					if on_done then
						on_done(nil, err)
					end
					return
				end
				notify.clear()
				local current = vim.tbl_extend("force", {}, issue)
				current.content_version = details.content_version
				open(
					{ repo_slug = issue.repo_full_name, issue = current, details = details, on_done = on_done },
					service,
					api
				)
			end)
		end,
	}
end

return M
