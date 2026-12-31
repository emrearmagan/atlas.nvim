local editor = require("atlas.issues.providers.azure.ui.editor")
local form = require("atlas.ui.form")
local issues = require("atlas.issues.providers.azure.api.issues")
local notify = require("atlas.core.notify")

describe("Azure work item updates", function()
	local buf

	before_each(function()
		buf = vim.api.nvim_create_buf(false, true)
	end)

	after_each(function()
		vim.api.nvim_buf_delete(buf, { force = true })
	end)

	it("does not overwrite an unchanged HTML description when saving a title", function()
		local content, options, saved
		local handle = { editor_buf = buf, statusline = { notify = function() end } }
		stub(notify, "loading")
		stub(notify, "clear")
		stub(form, "open", function(opts)
			options = opts
			content = { title = opts.initial_title, body = opts.initial_body }
			return handle
		end)
		stub(form, "get_content", function()
			return content
		end)
		stub(form, "close")
		stub(issues, "list_types", function(_, done)
			done({ { name = "Task" } })
		end)
		stub(issues, "fetch_issue", function(_, _, done)
			done({
				title = "Title",
				description = "<p>Existing body</p>",
				description_format = "html",
				assignees = {},
				labels = {},
			})
		end)
		stub(issues, "update", function(_, fields, done, opts)
			saved = { fields = fields, format = opts.format }
			done(true)
		end)
		---@diagnostic disable-next-line: missing-fields
		editor.edit({ key = "42", project = "Platform", type = { name = "Task" } }, function() end)
		content.title = "Updated title"
		options.submit(handle)
		assert.same({ fields = { ["System.Title"] = "Updated title" }, format = "html" }, saved)
	end)
end)
