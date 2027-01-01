local config = require("atlas.config")
local icons = require("atlas.ui.shared.icons")
local logger = require("atlas.core.logger")
local mapper = require("atlas.issues.providers.jira.api.mapper")

local function issue_raw()
	return {
		id = "10042",
		key = "KAN-42",
		fields = {
			summary = "My issue",
			issuetype = { id = "10001", name = "Task" },
			project = {
				id = "10000",
				key = "KAN",
				name = "Kanban",
				self = "https://jira.example/rest/api/3/project/10000",
			},
			priority = { name = "High" },
		},
	}
end

describe("Jira issue mapping", function()
	it("hydrates Jira detail fields", function()
		local raw = issue_raw()
		raw.fields.description = { type = "doc", version = 1, content = {} }
		raw.fields.labels = { "backend" }
		raw.fields.customfield_10038 = { value = "Platform" }
		raw.fields.customfield_10003 = { "Ada" }
		raw.names = { customfield_10038 = "Team" }
		raw.schema = { customfield_10038 = { type = "option" } }
		raw.fields.attachment = {
			{
				id = "10000",
				filename = "screen.png",
				mimeType = "image/png",
				size = 7855,
				content = "https://example.atlassian.net/rest/api/3/attachment/content/10000",
				created = "2026-01-01T10:00:00.000+0000",
			},
		}

		local details = mapper.to_issue_details(raw, { { id = "customfield_10038" }, { id = "customfield_10003" } })

		assert.same(raw.fields.description, details.raw_description)
		assert.same({ { name = "backend" } }, details.labels)
		assert.same({
			{
				id = "10000",
				filename = "screen.png",
				mime_type = "image/png",
				size = 7855,
				url = "https://example.atlassian.net/rest/api/3/attachment/content/10000",
				created_at = "2026-01-01T10:00:00.000+0000",
			},
		}, details.attachments)
		local team = details.custom_fields.customfield_10038
		local approvers = details.custom_fields.customfield_10003
		assert.same({ "Team", "select", "Platform" }, { team.name, team.kind, team.value.label })
		assert.same({ "customfield_10003", "Ada" }, { approvers.name, approvers.value.label })
	end)

	it("uses the generic icon and a dynamic color for custom issue types", function()
		local icon = assert(mapper.to_issue_type({ id = "10002", name = "Custom" }).icon)

		assert.equal(icons.get("issue"), icon.icon)
		assert.matches("^AtlasDynColor%d+$", icon.hl_group)
	end)

	it("maps raw values to labels", function()
		for _, case in ipairs({
			{ "Platform", "Platform" },
			{ 5, "5" },
			{ { displayName = "Ada" }, "Ada" },
			{ { { value = "A" }, { name = "B" } }, "A, B" },
			{ {} },
			{ { type = "doc", version = 1, content = {} } },
			{ vim.NIL },
		}) do
			local field = mapper.to_field("customfield_1", {}, case[1])
			assert.equal(case[2], field.value and field.value.label)
		end
	end)

	it("shows configured fields in config order", function()
		local options = config.options
		config.options = {
			issues = {
				jira = {
					issue_types = {},
					projects = {
						KAN = {
							fields = {
								{ id = "customfield_2", display = "header", hl_group = "AtlasTextMuted" },
								{
									id = "customfield_1",
									name = "Team",
									format = function(field)
										return field.kind .. ": " .. field.raw.value
									end,
								},
								{ id = "customfield_3" },
								{
									id = "customfield_4",
									format = function()
										error("boom")
									end,
								},
							},
						},
					},
				},
			},
		}

		local raw = issue_raw()
		raw.fields.customfield_1 = { value = "Platform" }
		raw.fields.customfield_2 = "Hi"
		raw.fields.customfield_4 = "x"
		raw.names = { customfield_2 = "Notes" }
		raw.schema = { customfield_1 = { type = "option" } }
		local logerror = stub(logger, "logerror")
		local details = mapper.to_issue_details(raw, config.options.issues.jira.projects.KAN.fields)

		assert.same({
			{ name = "Notes", formatted = "Hi", hl_group = "AtlasTextMuted", display = "header" },
			{ name = "Team", formatted = "select: Platform", display = "chip" },
		}, mapper.to_shown_fields("KAN-1", details.custom_fields))
		assert.stub(logerror).was.called(1)
		logerror:revert()
		config.options = options
	end)

	it("maps create metadata fields to kinds and options", function()
		assert.same(
			{
				id = "customfield_1",
				name = "Team",
				required = true,
				kind = "select",
				options = { { id = "1", name = "Platform" }, { id = "2", name = "High" } },
			},
			mapper.to_field("customfield_1", {
				name = "Team",
				required = true,
				schema = { type = "option" },
				allowedValues = { { id = "1", value = "Platform" }, { id = 2, name = "High" }, { name = "No id" } },
			})
		)
		for _, case in ipairs({
			{ { type = "option" }, "select" },
			{ { type = "array", items = "option" }, "multi_select", { { id = "1", value = "A" } } },
			{ { type = "string", custom = "com.atlassian.jira.plugin.system.customfieldtypes:textfield" }, "text" },
			{ { type = "number" }, "number" },
			{ { type = "date" }, "date" },
			{ { type = "array", items = "string" }, "labels" },
			{ { type = "array", items = "json", custom = "com.pyxis.greenhopper.jira:gh-sprint" }, "sprint" },
			{ { type = "string", system = "environment" }, "paragraph" },
			{ { type = "string", custom = "com.atlassian.jira.plugin.system.customfieldtypes:textarea" }, "paragraph" },
			{ { type = "string", custom = "com.pyxis.greenhopper.jira:jsw-issue-color" } },
			{ { type = "user" } },
		}) do
			assert.equal(case[2], mapper.to_field("customfield_1", { schema = case[1], allowedValues = case[3] }).kind)
		end
	end)

	it("maps current values to initial create field values", function()
		local document = {
			type = "doc",
			version = 1,
			content = { { type = "paragraph", content = { { type = "text", text = "macOS 15" } } } },
		}
		for _, case in ipairs({
			{
				field = { schema = { type = "priority" }, allowedValues = { { id = "3", name = "Medium" } } },
				value = { id = "3", name = "Medium" },
				expected = { label = "Medium", value = { id = "3" } },
			},
			{
				field = {
					schema = { type = "array", items = "option" },
					allowedValues = { { id = "1", value = "A" }, { id = "2", value = "B" } },
				},
				value = { { id = "1", value = "A" }, { id = "2", value = "B" } },
				expected = { label = "A, B", value = { { id = "1" }, { id = "2" } } },
			},
			{
				field = { schema = { type = "array", items = "string" } },
				value = { "one", "two" },
				expected = { label = "one, two", value = { "one", "two" } },
			},
			{ field = { schema = { type = "number" } }, value = 5, expected = { label = "5", value = 5 } },
			{
				field = { schema = { custom = "com.pyxis.greenhopper.jira:gh-sprint" } },
				value = {
					{ id = 2, name = "Sprint 2", state = "closed" },
					{ id = 3, name = "Sprint 3", state = "active" },
				},
				expected = { label = "Sprint 3", value = 3 },
			},
			{
				field = { schema = { custom = "com.pyxis.greenhopper.jira:gh-sprint" } },
				value = { { id = 2, name = "Sprint 2", state = "closed" } },
			},
			{
				field = { schema = { type = "string", system = "environment" } },
				value = document,
				expected = { label = "macOS 15", value = document },
			},
			{ field = { schema = { type = "array", items = "string" } }, value = {} },
			{
				field = { schema = { type = "option" }, allowedValues = { { id = "1", value = "A" } } },
				value = vim.NIL,
			},
		}) do
			assert.same(case.expected, mapper.to_field("customfield_1", case.field, case.value).value)
		end
	end)
end)
