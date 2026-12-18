local M = {}

local form = require("atlas.ui.form")
local highlights = require("atlas.ui.highlights")
local icons = require("atlas.ui.shared.icons")
local issues = require("atlas.issues.providers.linear.api.issues")
local metadata = require("atlas.issues.providers.linear.api.metadata")
local notify = require("atlas.core.notify")
local picker = require("atlas.ui.picker")
local requests = require("atlas.core.requests")

M.PRIORITIES = {
	{ value = 0, label = "No priority" },
	{ value = 1, label = "Urgent" },
	{ value = 2, label = "High" },
	{ value = 3, label = "Medium" },
	{ value = 4, label = "Low" },
}
local PRIORITIES = M.PRIORITIES

---@class LinearIssueEditorState
---@field team LinearTeam
---@field issue LinearIssue|nil
---@field on_done (fun(issue: LinearIssue|nil, err: string|nil))|nil
---@field state LinearState|nil
---@field assignee AtlasUser|nil
---@field priority integer
---@field labels LinearLabel[]
---@field project LinearProject|nil
---@field parent IssueRef|nil
---@field estimate number|nil
---@field due_date string|nil
---@field initial table
---@field requests AtlasRequestScope
---@field loading table<string, boolean>
---@field submitting boolean

---Form state as IssueCreateInput / IssueUpdateInput fields.
---@param state LinearIssueEditorState
---@param content { title: string, body: string }
---@return table
local function values(state, content)
	local label_ids = vim.tbl_map(function(label)
		return label.id
	end, state.labels)
	table.sort(label_ids)
	return {
		title = vim.trim(content.title),
		description = content.body,
		stateId = state.state and state.state.id,
		assigneeId = state.assignee and state.assignee.id,
		priority = state.priority,
		labelIds = label_ids,
		projectId = state.project and state.project.id,
		parentId = state.parent and state.parent.key,
		estimate = state.estimate,
		dueDate = state.due_date,
	}
end

---@param state LinearIssueEditorState
---@param content { title: string, body: string }
---@return table|nil input, boolean changed
local function payload(state, content)
	local current = values(state, content)
	if not state.issue then
		current.teamId = state.team.id
		if current.description == "" then
			current.description = nil
		end
		if #current.labelIds == 0 then
			current.labelIds = nil
		end
		return current, true
	end
	local changes = {}
	for key, value in pairs(current) do
		if not vim.deep_equal(value, state.initial[key]) then
			changes[key] = value
		end
	end
	for key in pairs(state.initial) do
		if current[key] == nil then
			changes[key] = vim.NIL
		end
	end
	return changes, next(changes) ~= nil
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
---@return boolean
local function is_modified(state, editor)
	return not vim.deep_equal(values(state, form.get_content(editor)), state.initial)
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
local function render_loading(state, editor)
	form.render_meta(editor)
	if not state.submitting and editor.statusline.loading_spinner then
		local pending = next(state.loading)
		if pending then
			editor.statusline:notify("loading", "Loading " .. pending .. "...")
		else
			editor.statusline:clear_notice()
		end
	end
end

---Loads team metadata, then hands the items to `pick` unless the form went away meanwhile.
---@param state LinearIssueEditorState
---@param editor AtlasForm
---@param name string
---@param load fun(team_id: string, done: fun(items: table[]|nil, err: string|nil)): any
---@param pick fun(items: table[])
local function load_and_pick(state, editor, name, load, pick)
	if state.submitting or state.loading[name] then
		return
	end
	state.loading[name] = true
	editor.statusline:notify("loading", "Loading " .. name .. "...")
	form.render_meta(editor)

	state.requests.run(function(done)
		return load(state.team.id, done)
	end, function(items, err)
		state.loading[name] = nil
		if state.submitting or editor.closed then
			return
		end
		if err or not items then
			form.render_meta(editor)
			editor.statusline:notify("error", err or ("Unable to load " .. name))
			return
		end
		render_loading(state, editor)
		pick(items)
	end)
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
---@param field string
---@return fun(value: any)
local function setter(state, editor, field)
	return function(value)
		if not editor.closed and not state.submitting then
			state[field] = value
			form.render_meta(editor)
		end
	end
end

---@param title string
---@param items table[]
---@param empty string|nil label of the "clear" entry
---@param format fun(item: table): string, string|nil
---@param set fun(value: table|nil)
local function select_one(title, items, empty, format, set)
	local none = { name = empty }
	picker.select({
		title = title,
		items = empty and vim.list_extend({ none }, items) or items,
		format_item = function(item)
			if item == none then
				return item.name, "AtlasTextMuted"
			end
			return format(item)
		end,
		on_select = function(selected)
			if selected then
				set(selected ~= none and selected or nil)
			end
		end,
	})
end

---@param item { name: string }
---@return string
local function by_name(item)
	return item.name
end

---@param priority integer
---@return string, string|nil
function M.format_priority(priority)
	local label = PRIORITIES[priority + 1] and PRIORITIES[priority + 1].label or "No priority"
	if priority == 0 then
		return label, "AtlasTextMuted"
	end
	local icon, hl = icons.get(label, "priority")
	return icon .. " " .. label, hl
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
local function select_state(state, editor)
	load_and_pick(state, editor, "status", metadata.list_states, function(items)
		select_one("Status", items, nil, by_name, setter(state, editor, "state"))
	end)
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
local function select_assignee(state, editor)
	load_and_pick(state, editor, "assignee", metadata.list_members, function(items)
		select_one("Assignee", items, "Unassigned", function(user)
			return icons.get("user") .. " " .. user.name
		end, setter(state, editor, "assignee"))
	end)
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
local function select_labels(state, editor)
	load_and_pick(state, editor, "labels", metadata.list_labels, function(items)
		picker.multi_select({
			title = "Labels",
			items = items,
			selected = state.labels,
			key = function(label)
				return label.id
			end,
			format_item = by_name,
			on_done = setter(state, editor, "labels"),
		})
	end)
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
local function select_project(state, editor)
	load_and_pick(state, editor, "project", metadata.list_projects, function(items)
		select_one("Project", items, "None", by_name, setter(state, editor, "project"))
	end)
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
local function select_priority(state, editor)
	picker.select({
		title = "Priority",
		items = PRIORITIES,
		format_item = function(item)
			return M.format_priority(item.value)
		end,
		on_select = function(item)
			if item then
				setter(state, editor, "priority")(item.value)
			end
		end,
	})
end

---@param prompt string
---@param default string|nil
---@param parse fun(input: string): any, string|nil returns the value or an error
---@param set fun(value: any)
---@param editor AtlasForm
local function input(prompt, default, parse, set, editor)
	vim.ui.input({ prompt = prompt, default = default or "" }, function(text)
		if text == nil then
			return
		end
		text = vim.trim(text)
		if text == "" then
			set(nil)
			return
		end
		local value, err = parse(text)
		if err then
			editor.statusline:notify("warn", err)
			return
		end
		set(value)
	end)
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
local function edit_parent(state, editor)
	input("Parent issue (e.g. ROB-1, empty to clear): ", state.parent and state.parent.key, function(text)
		local key = text:upper()
		if not key:match("^%w+%-%d+$") then
			return nil, "Parent must be an issue key like ROB-1"
		end
		return { key = key }
	end, setter(state, editor, "parent"), editor)
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
local function edit_estimate(state, editor)
	input("Estimate (empty to clear): ", state.estimate and tostring(state.estimate), function(text)
		local value = tonumber(text)
		-- IssueUpdateInput.estimate is an Int.
		if not value or value % 1 ~= 0 then
			return nil, "Estimate must be a whole number"
		end
		return value
	end, setter(state, editor, "estimate"), editor)
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
local function edit_due_date(state, editor)
	input("Due date (YYYY-MM-DD, empty to clear): ", state.due_date, function(text)
		if not text:match("^%d%d%d%d%-%d%d%-%d%d$") then
			return nil, "Due date must look like 2026-12-31"
		end
		return text
	end, setter(state, editor, "due_date"), editor)
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
local function select_field(state, editor)
	if state.submitting then
		return
	end
	local fields = {
		{ name = "Status", edit = select_state },
		{ name = "Priority", edit = select_priority },
		{ name = "Project", edit = select_project },
		{ name = "Parent", edit = edit_parent },
		{ name = "Estimate", edit = edit_estimate },
		{ name = "Due date", edit = edit_due_date },
	}
	picker.select({
		title = "Field",
		items = fields,
		format_item = by_name,
		on_select = function(field)
			if field and not editor.closed then
				field.edit(state, editor)
			end
		end,
	})
end

---@param key string
---@param value string|nil
---@param empty string
---@param loading boolean|nil
---@return AtlasFormMetaField
local function meta_field(key, value, empty, loading)
	return {
		key = key,
		value = value or empty,
		hl = value and "Normal" or "AtlasTextMuted",
		loading = loading,
	}
end

---@param state LinearIssueEditorState
---@return AtlasFormMetaRow[]
local function render_meta(state)
	local labels = meta_field("Labels:", nil, "None", state.loading.labels)
	if #state.labels > 0 then
		labels.value, labels.spans = "", {}
		for _, label in ipairs(state.labels) do
			if labels.value ~= "" then
				labels.value = labels.value .. " "
			end
			local text = " " .. label.name .. " "
			table.insert(labels.spans, {
				start_col = #labels.value,
				end_col = #labels.value + #text,
				hl_group = highlights.chip(label.color),
			})
			labels.value = labels.value .. text
		end
	end

	local priority_value, priority_hl = M.format_priority(state.priority)
	local assignee =
		meta_field("Assignee:", state.assignee and state.assignee.name, "Unassigned", state.loading.assignee)
	assignee.value = icons.get("user") .. " " .. assignee.value
	return {
		{
			{ key = "Team:", value = state.team.key, hl = highlights.dynamic_for(state.team.key:lower()) },
			meta_field("Status:", state.state and state.state.name, "Default", state.loading.status),
		},
		{ assignee, { key = "Priority:", value = priority_value, hl = priority_hl } },
		{
			meta_field("Project:", state.project and state.project.name, "None", state.loading.project),
			meta_field("Parent:", state.parent and state.parent.key, "None"),
		},
		{
			meta_field("Estimate:", state.estimate and tostring(state.estimate), "None"),
			meta_field("Due:", state.due_date, "None"),
		},
		{ labels },
	}
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
local function submit(state, editor)
	if state.submitting then
		return
	end
	local content = form.get_content(editor)
	if vim.trim(content.title) == "" then
		editor.statusline:notify("warn", "Title is required")
		return
	end
	local input_fields, changed = payload(state, content)
	if not changed then
		form.close(editor)
		return
	end

	state.submitting = true
	vim.bo[editor.editor_buf].modifiable = false
	editor.statusline:notify("loading", state.issue and "Updating issue..." or "Creating issue...")

	local function done(saved, err)
		if not saved then
			state.submitting = false
			err = err or "Unable to save issue"
			if not editor.closed then
				vim.bo[editor.editor_buf].modifiable = true
				editor.statusline:notify("error", err)
			else
				notify.error(err)
				if state.on_done then
					state.on_done(nil, err)
				end
			end
			return
		end
		form.close(editor)
		state.submitting = false
		if state.on_done then
			state.on_done(saved, nil)
		end
	end

	if state.issue then
		issues.update_issue(state.issue.key, input_fields, done)
	else
		issues.create_issue(input_fields, done)
	end
end

---@param state LinearIssueEditorState
---@param editor AtlasForm
local function close(state, editor)
	if state.submitting then
		return
	elseif not is_modified(state, editor) then
		form.close(editor)
		return
	end
	vim.ui.input({ prompt = "Discard issue changes? [y/N]: " }, function(answer)
		if not state.submitting and vim.trim(answer or ""):lower() == "y" then
			form.close(editor)
		end
	end)
end

---@param team LinearTeam
---@param issue LinearIssue|nil
---@param details LinearIssueDetails|nil
---@param on_done (fun(issue: LinearIssue|nil, err: string|nil))|nil
---@return AtlasForm
local function open_editor(team, issue, details, on_done)
	details = details or {}
	---@type LinearIssueEditorState
	local state = {
		team = team,
		issue = issue,
		on_done = on_done,
		state = details.state,
		assignee = details.assignees and details.assignees[1],
		priority = details.priority_value or 0,
		labels = details.labels or {},
		project = details.project,
		parent = details.parent,
		estimate = details.story_points,
		due_date = details.duedate,
		initial = {},
		requests = requests.new(),
		loading = {},
		submitting = false,
	}
	state.initial = values(state, { title = details.title or "", body = details.description or "" })

	return form.open({
		header = issue and ("Edit issue " .. issue.key) or ("Create issue in " .. team.key),
		initial_title = state.initial.title,
		initial_body = state.initial.description,
		completion = {
			context = { provider = "linear", project = team.key, issue = issue and { key = issue.key } },
		},
		is_modified = function(editor)
			return is_modified(state, editor)
		end,
		meta = function()
			return render_meta(state)
		end,
		keymaps = {
			{
				keymap = "editor.assignees",
				action = function(editor)
					select_assignee(state, editor)
				end,
			},
			{
				keymap = "editor.labels",
				action = function(editor)
					select_labels(state, editor)
				end,
			},
			{
				keymap = "editor.fields",
				action = function(editor)
					select_field(state, editor)
				end,
			},
		},
		submit = function(editor)
			submit(state, editor)
		end,
		close = function(editor)
			close(state, editor)
		end,
		on_closed = function()
			state.requests.cancel()
			if not state.submitting and state.on_done then
				state.on_done(nil, nil)
			end
		end,
	})
end

---@param team LinearTeam
---@param on_done (fun(issue: LinearIssue|nil, err: string|nil))|nil
---@return AtlasForm
function M.open(team, on_done)
	return open_editor(team, nil, nil, on_done)
end

---@param issue LinearIssue
---@param on_done (fun(issue: LinearIssue|nil, err: string|nil))|nil
---@return AtlasRequestScope
function M.edit(issue, on_done)
	notify.loading("Loading " .. issue.key .. "...")
	local scope = requests.new()
	scope.run(function(done)
		return issues.fetch_issue(issue, { force_refresh = true }, done)
	end, function(details, err)
		if not details or not details.team then
			err = err or "Unable to load issue"
			notify.error(err)
			if on_done then
				on_done(nil, err)
			end
			return
		end
		notify.clear()
		open_editor(details.team, issue, details, on_done)
	end)
	return scope
end

return M
