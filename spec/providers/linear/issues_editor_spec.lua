local editor_name = "atlas.issues.providers.linear.ui.editor"
local api_name = "atlas.issues.providers.linear.api.issues"
local metadata_name = "atlas.issues.providers.linear.api.metadata"
local form_name = "atlas.ui.form"
local notify_name = "atlas.core.notify"
local picker_name = "atlas.ui.picker"
local module_names = { editor_name, api_name, metadata_name, form_name, notify_name, picker_name }

describe("Linear issue editor", function()
	local original = {}
	local original_bo
	local content, options, created, updated, pick
	local handle

	local team = { id = "team-uuid", key = "ROB", name = "Robson" }

	before_each(function()
		for _, name in ipairs(module_names) do
			original[name] = package.loaded[name]
			package.loaded[name] = nil
		end
		original_bo = vim.bo
		vim.bo = { [1] = { modifiable = true } }
		created, updated, pick = nil, nil, nil
		handle = { editor_buf = 1, statusline = { notify = function() end, clear_notice = function() end } }
		package.loaded[notify_name] = { loading = function() end, clear = function() end, error = function() end }
		package.loaded[picker_name] = {
			select = function(opts)
				pick = opts
			end,
		}
		package.loaded[metadata_name] = {
			list_members = function(_, done)
				done({ { id = "user-2", name = "Other" } })
			end,
		}
		package.loaded[form_name] = {
			open = function(opts)
				options = opts
				content = { title = opts.initial_title, body = opts.initial_body }
				return handle
			end,
			get_content = function()
				return content
			end,
			render_meta = function() end,
			close = function() end,
		}
		package.loaded[api_name] = {
			fetch_issue = function(_, _, done)
				done({
					title = "Title",
					description = "Body",
					team = team,
					state = { id = "state-1", name = "Todo", type = "unstarted" },
					assignees = { { id = "user-1", name = "Me" } },
					priority_value = 3,
					labels = { { id = "label-b", name = "Bug" }, { id = "label-a", name = "Feature" } },
					parent = { key = "ROB-1" },
					story_points = 2,
					duedate = "2027-01-15",
				})
			end,
			create_issue = function(input, done)
				created = input
				done({ key = "ROB-9" })
			end,
			update_issue = function(key, input, done)
				updated = { key = key, input = input }
				done({ key = key })
			end,
		}
	end)

	after_each(function()
		vim.bo = original_bo
		for _, name in ipairs(module_names) do
			package.loaded[name] = original[name]
		end
	end)

	---@param id string
	local function keymap(id)
		for _, item in ipairs(options.keymaps) do
			if item.keymap == id then
				return item.action
			end
		end
	end

	it("maps a new issue to issueCreate input", function()
		local result
		require(editor_name).open(team, function(issue)
			result = issue
		end)
		content = { title = "  New issue  ", body = "Some **markdown**" }
		options.submit(handle)
		assert.same(
			{ teamId = "team-uuid", title = "New issue", description = "Some **markdown**", priority = 0 },
			created
		)
		assert.same({ key = "ROB-9" }, result)
	end)

	it("requires a title", function()
		require(editor_name).open(team, function() end)
		content = { title = " ", body = "" }
		options.submit(handle)
		assert.is_nil(created)
	end)

	it("sends only the changed fields to issueUpdate", function()
		require(editor_name).edit({ key = "ROB-5" }, function() end)
		assert.is_false(options.is_modified(handle))
		content = { title = "New title", body = "New body" }
		options.submit(handle)
		assert.same({ key = "ROB-5", input = { title = "New title", description = "New body" } }, updated)
	end)

	it("sends null to clear a field and the new value for picked fields", function()
		require(editor_name).edit({ key = "ROB-5" }, function() end)

		keymap("editor.assignees")(handle)
		pick.on_select(pick.items[1]) -- "Unassigned"

		keymap("editor.fields")(handle)
		pick.on_select(vim.tbl_filter(function(field)
			return field.name == "Priority"
		end, pick.items)[1])
		pick.on_select(pick.items[2]) -- Urgent

		assert.is_true(options.is_modified(handle))
		options.submit(handle)
		assert.same({ key = "ROB-5", input = { assigneeId = vim.NIL, priority = 1 } }, updated)
	end)

	it("closes without a request when nothing changed", function()
		require(editor_name).edit({ key = "ROB-5" }, function() end)
		options.submit(handle)
		assert.is_nil(updated)
	end)
end)
