local M = {}

local commits = require("atlas.pulls.editor.create.commits")
local console = require("atlas.ui.console")
local create_context = require("atlas.pulls.editor.create.context")
local description = require("atlas.pulls.editor.create.description")
local form = require("atlas.ui.form")
local git = require("atlas.core.git")
local meta = require("atlas.pulls.editor.meta")
local notify = require("atlas.core.notify")
local picker = require("atlas.ui.picker")
local presentation = require("atlas.pulls.ui.presentation")
local prompt = require("atlas.ui.prompt")
local providers = require("atlas.providers")
local requests = require("atlas.core.requests")
local utils = require("atlas.ui.shared.utils")

---@class PullsCreatePRState
---@field context PullsCreateContext
---@field completion_context AtlasCompletionContext|nil
---@field draft boolean
---@field reviewer_candidates PullsReviewerCandidate[]
---@field reviewer_candidates_error string|nil
---@field reviewers PullsReviewerCandidate[]
---@field reviewers_loading boolean
---@field commits_buf integer
---@field requests AtlasRequestScope
---@field description_request { cancel: fun() }|nil
---@field description_loading boolean
---@field generated_body string
---@field initial_base string
---@field branches_loading boolean
---@field submitting boolean
---@field write PullsWriteCapability

---@param branch PullsCreateBranch
---@return string
local function ref_name(branch)
	return branch.remote.name .. "/" .. branch.branch
end

---@param state PullsCreatePRState
---@return AtlasTarget
local function repository(state)
	return state.context.base.remote.target --[[@as AtlasTarget]]
end

---@param state PullsCreatePRState
---@return string
local function repo_slug(state)
	return repository(state).repo_full_name --[[@as string]]
end

---@param state PullsCreatePRState
---@param editor AtlasForm
local function refresh_description(state, editor)
	if state.description_request then
		state.description_request.cancel()
	end
	state.description_loading = true
	editor.statusline:notify("loading", "Updating description...")
	form.render_meta(editor)

	state.description_request = state.requests.run(function(done)
		return description.build(
			state.context.root,
			repository(state),
			ref_name(state.context.base),
			state.context.head.branch,
			done
		)
	end, function(content, err)
		state.description_loading = false
		form.render_meta(editor)
		if not content then
			---@cast err string
			editor.statusline:notify("error", err)
			return
		end

		if form.get_content(editor).body == state.generated_body then
			form.set_content(editor, { body = content.body })
		end
		state.generated_body = content.body
		commits.render(state.commits_buf, content)
		editor.statusline:clear_notice()
	end)
end

---@param state PullsCreatePRState
---@param editor AtlasForm
local function refresh_reviewers(state, editor)
	if not state.write.fetch_reviewer_candidates then
		return
	end

	local slug = repo_slug(state)
	state.reviewer_candidates = {}
	state.reviewer_candidates_error = nil
	state.reviewers = {}
	state.reviewers_loading = true
	form.render_meta(editor)
	state.requests.run(function(done)
		return state.write.fetch_reviewer_candidates({ repo_slug = slug }, done)
	end, function(candidates, err)
		if editor.closed or state.submitting or slug ~= repo_slug(state) then
			return
		end

		state.reviewers_loading = false
		if err then
			state.reviewer_candidates_error = err
			editor.statusline:notify("warn", err)
			form.render_meta(editor)
			return
		end

		state.reviewer_candidates = candidates or {}
		state.reviewers = vim.tbl_filter(function(reviewer)
			return reviewer.selected
		end, state.reviewer_candidates)
		form.render_meta(editor)
	end)
end

---@param state PullsCreatePRState
---@param editor AtlasForm
local function select_base(state, editor)
	if state.branches_loading or state.submitting then
		return
	end
	state.branches_loading = true
	form.render_meta(editor)

	state.requests.run(function(done)
		return create_context.load_branches(state.context, done)
	end, function(options, err)
		state.branches_loading = false
		form.render_meta(editor)
		if not options then
			---@cast err string
			editor.statusline:notify("error", err)
			return
		end

		local current = state.context.base
		local initial_index
		for i, option in ipairs(options) do
			if option.remote.name == current.remote.name and option.branch == current.branch then
				initial_index = i
				break
			end
		end

		picker.select({
			title = "Target branch",
			items = options,
			initial_index = initial_index,
			format_item = ref_name,
			on_select = function(option)
				if
					option
					and (option.remote.name ~= current.remote.name or option.branch ~= current.branch)
					and not editor.closed
					and not state.submitting
				then
					local previous = repo_slug(state)
					state.context.base = option
					local slug = repo_slug(state)
					if state.completion_context then
						state.completion_context.repository = slug
					end
					refresh_description(state, editor)
					if slug ~= previous then
						refresh_reviewers(state, editor)
					end
				end
			end,
		})
	end)
end

---@param state PullsCreatePRState
---@param editor AtlasForm
local function select_reviewers(state, editor)
	if state.submitting or state.reviewers_loading then
		return
	end
	if #state.reviewer_candidates == 0 then
		local message = state.reviewer_candidates_error or "No reviewer candidates available"
		editor.statusline:notify(state.reviewer_candidates_error and "warn" or "info", message)
		return
	end

	picker.multi_select({
		title = "Reviewers",
		items = state.reviewer_candidates,
		selected = state.reviewers,
		key = function(reviewer)
			return reviewer.provider_id
		end,
		format_item = function(reviewer)
			return reviewer.label
		end,
		on_done = function(selected)
			if not editor.closed and not state.submitting then
				state.reviewers = selected
				form.render_meta(editor)
			end
		end,
	})
end

---@param state PullsCreatePRState
---@param editor AtlasForm
local function preview_diff(state, editor)
	if state.description_loading or state.submitting then
		return
	end

	state.requests.run(function(done)
		return git.diff_revisions(state.context.root, ref_name(state.context.base), state.context.head.branch, done)
	end, function(base, head, err)
		if err then
			editor.statusline:notify("error", err)
			return
		end

		editor.statusline:clear_notice()
		require("atlas.pulls.diff").open_range({ root = state.context.root, base = base, head = head })
	end)
end

---@param state PullsCreatePRState
---@param editor AtlasForm
local function submit(state, editor)
	if state.submitting then
		return
	end
	if state.description_loading or state.branches_loading or state.reviewers_loading then
		editor.statusline:notify("warn", "Wait for loading to finish")
		return
	end

	local content = form.get_content(editor)
	local title = vim.trim(content.title)
	if title == "" then
		editor.statusline:notify("warn", "Title is required")
		return
	end
	local head, base = state.context.head, state.context.base
	if head.branch == base.branch and create_context.same_repository(head.remote, base.remote) then
		editor.statusline:notify("warn", "Head and base branches must differ")
		return
	end

	local opts = {
		repo_slug = repo_slug(state),
		title = title,
		body = content.body,
		head = head.branch,
		head_repo_slug = head.remote.target and head.remote.target.repo_full_name or nil,
		base = base.branch,
		draft = state.draft,
		reviewers = state.reviewers,
	}
	state.submitting = true
	state.requests.cancel()
	state.requests = requests.new()
	vim.bo[editor.editor_buf].modifiable = false

	---@param result PullsCreatePRResult|nil
	---@param err string|nil
	local function done(result, err)
		state.submitting = false
		if not result then
			---@cast err string
			if editor.closed then
				notify.error(err)
			else
				vim.bo[editor.editor_buf].modifiable = true
				editor.statusline:notify("error", err)
			end
			return
		end

		local was_closed = editor.closed
		form.close(editor)
		local message = result.message or "PR created"
		if result.url then
			message = message .. ": " .. result.url
			pcall(vim.fn.setreg, "+", result.url)
		end
		notify.info(message, { vim_notify = true })
		if result.url and not was_closed then
			require("atlas.commands.open").open(result.url)
		end
	end

	editor.statusline:notify("loading", "Pushing " .. head.branch .. " to " .. head.remote.name .. "...")
	console.clear()
	state.requests.run(function(callback)
		return git.push_branch(
			state.context.root,
			head.branch,
			head.remote.name,
			callback,
			{ set_upstream = not state.context.has_upstream }
		)
	end, function(ok, err)
		if not ok then
			done(nil, err)
			return
		end

		editor.statusline:notify("loading", "Creating pull request...")
		state.write.create(opts, done)
	end)
end

---@param state PullsCreatePRState
---@param editor AtlasForm
---@return boolean
local function is_modified(state, editor)
	local content = form.get_content(editor)
	if
		vim.trim(content.title) ~= vim.trim(editor.opts.initial_title)
		or content.body ~= state.generated_body
		or state.draft
		or ref_name(state.context.base) ~= state.initial_base
	then
		return true
	end
	local selected = {}
	for _, reviewer in ipairs(state.reviewers) do
		selected[reviewer.provider_id] = true
	end
	for _, reviewer in ipairs(state.reviewer_candidates) do
		if (reviewer.selected == true) ~= (selected[reviewer.provider_id] == true) then
			return true
		end
	end
	return false
end

---@param state PullsCreatePRState
---@param editor AtlasForm
local function close(state, editor)
	if state.submitting then
		return
	elseif not is_modified(state, editor) then
		form.close(editor)
	else
		prompt.confirm("Discard PR changes?", function()
			if not state.submitting then
				form.close(editor)
			end
		end)
	end
end

---@param state PullsCreatePRState
---@return AtlasFormMetaRow[]
local function render_meta(state)
	local reviewers = vim.tbl_map(function(reviewer)
		return reviewer.label
	end, state.reviewers)

	local rows = {
		{
			{
				key = "Repo:",
				value = repo_slug(state),
				hl = presentation.repo_hl(repo_slug(state)),
			},
		},
		{
			{ key = "Head:", value = ref_name(state.context.head) },
			{
				key = "Base:",
				value = ref_name(state.context.base),
				loading = state.description_loading or state.branches_loading,
			},
		},
		{
			{
				key = "State:",
				value = state.draft and "DRAFT" or "READY",
				hl = presentation.pr_state_hl(state.draft and "draft" or "open"),
			},
		},
	}
	if state.write.fetch_reviewer_candidates then
		local empty = state.reviewer_candidates_error and "Unavailable" or "None"
		local field = meta.people("Reviewers:", reviewers, empty)
		field.loading = state.reviewers_loading
		rows[#rows + 1] = { field }
	end
	return rows
end

---@param state PullsCreatePRState
---@param content PullsCreateDescription
---@return AtlasForm
local function open_editor(state, content)
	local form_keymaps = {
		{
			keymap = "editor.base",
			action = function(editor)
				select_base(state, editor)
			end,
		},
	}
	if state.write.fetch_reviewer_candidates then
		form_keymaps[#form_keymaps + 1] = {
			keymap = "editor.reviewers",
			action = function(editor)
				select_reviewers(state, editor)
			end,
		}
	end
	form_keymaps[#form_keymaps + 1] = {
		keymap = "editor.draft",
		action = function(editor)
			if state.submitting then
				return
			end
			state.draft = not state.draft
			form.render_meta(editor)
		end,
	}
	form_keymaps[#form_keymaps + 1] = {
		keymap = "pulls.open_diff",
		action = function(editor)
			preview_diff(state, editor)
		end,
	}

	state.completion_context = { provider = repository(state).provider, repository = repo_slug(state) }
	local editor = form.open({
		header = "Create Pull Request",
		initial_title = content.title,
		initial_body = content.body,
		completion = {
			context = state.completion_context,
		},
		is_modified = function(current)
			return is_modified(state, current)
		end,
		meta = function()
			return render_meta(state)
		end,
		submit = function(current)
			submit(state, current)
		end,
		close = function(current)
			close(state, current)
		end,
		on_closed = function()
			state.requests.cancel()
			utils.buffer.delete(state.commits_buf)
		end,
		keymaps = form_keymaps,
	})
	commits.open(state.commits_buf, editor, content)
	return editor
end

function M.open()
	local scope = requests.new()
	notify.loading("Preparing pull request...")

	scope.run(create_context.load, function(context, err)
		if not context then
			notify.error(err)
			return
		end

		---@cast context PullsCreateContext
		local target = context.base.remote.target --[[@as AtlasTarget]]
		local provider = providers.load(target.provider, "pulls")
		local write = provider and provider.capabilities.write
		if not write or not write.create then
			notify.error("Provider does not support creating pull requests: " .. target.provider)
			return
		end

		scope.run(function(done)
			return description.build(context.root, target, ref_name(context.base), context.head.branch, done)
		end, function(loaded, content_err)
			local content = loaded or { title = "", body = "", commits = {}, diffstat = {} }

			---@type PullsCreatePRState
			local state = {
				context = context,
				draft = false,
				reviewer_candidates = {},
				reviewers = {},
				reviewers_loading = false,
				commits_buf = vim.api.nvim_create_buf(false, true),
				requests = requests.new(),
				description_loading = false,
				generated_body = content.body,
				initial_base = ref_name(context.base),
				branches_loading = false,
				submitting = false,
				write = write,
			}

			notify.clear()
			local editor = open_editor(state, content)
			if content_err then
				editor.statusline:notify("error", content_err)
			end
			refresh_reviewers(state, editor)
		end)
	end)
end

return M
