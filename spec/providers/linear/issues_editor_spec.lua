local editor = require("atlas.issues.providers.linear.ui.editor")
local form = require("atlas.ui.form")
local issues = require("atlas.issues.providers.linear.api.issues")
local metadata = require("atlas.issues.providers.linear.api.metadata")
local notify = require("atlas.core.notify")
local picker = require("atlas.ui.picker")

describe("Linear issue editor", function()
	local buf, handle, content, options, created, updated, pick

	local team = { id = "team-uuid", key = "ROB", name = "Robson" }

	before_each(function()
		buf = vim.api.nvim_create_buf(false, true)
		created, updated, pick = nil, nil, nil
		handle = { editor_buf = buf, statusline = { notify = function() end, clear_notice = function() end } }
		stub(notify, "loading")
		stub(notify, "clear")
		stub(notify, "error")
		stub(picker, "select", function(opts)
			pick = opts
		end)
		stub(metadata, "list_members", function(_, done)
			done({ { id = "user-2", name = "Other" } })
		end)
		stub(form, "open", function(opts)
			options = opts
			content = { title = opts.initial_title, body = opts.initial_body }
			return handle
		end)
		stub(form, "get_content", function()
			return content
		end)
		stub(form, "render_meta")
		stub(form, "close")
		stub(issues, "fetch_issue", function(_, _, done)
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
		end)
		stub(issues, "create_issue", function(input, done)
			created = input
			done({ key = "ROB-9" })
		end)
		stub(issues, "update_issue", function(key, input, done)
			updated = { key = key, input = input }
			done({ key = key })
		end)
	end)

	after_each(function()
		vim.api.nvim_buf_delete(buf, { force = true })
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
		editor.open(team, function(issue)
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
		editor.open(team, function() end)
		content = { title = " ", body = "" }
		options.submit(handle)
		assert.is_nil(created)
	end)

	it("sends only the changed fields to issueUpdate", function()
		---@diagnostic disable-next-line: missing-fields
		editor.edit({ key = "ROB-5" }, function() end)
		assert.is_false(options.is_modified(handle))
		content = { title = "New title", body = "New body" }
		options.submit(handle)
		assert.same({ key = "ROB-5", input = { title = "New title", description = "New body" } }, updated)
	end)

	it("sends null to clear a field and the new value for picked fields", function()
		---@diagnostic disable-next-line: missing-fields
		editor.edit({ key = "ROB-5" }, function() end)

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
end)
