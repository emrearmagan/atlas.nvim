local client = require("atlas.providers.jira.client")
local field_input = require("atlas.issues.providers.jira.ui.field_input")
local fields = require("atlas.issues.providers.jira.api.fields")

describe("Jira fields", function()
	it("adds sprint options to sprint fields", function()
		local request = stub(client, "request", function(_, endpoint, _, done)
			if endpoint:find("/sprint?", 1, true) then
				done({ values = { { id = 3, name = "Sprint 3" } } })
			elseif endpoint:find("/board?", 1, true) then
				done({ values = { { id = 7 } } })
			else
				done({
					fields = {},
					editmeta = {
						fields = {
							customfield_10020 = {
								name = "Sprint",
								schema = { custom = "com.pyxis.greenhopper.jira:gh-sprint" },
							},
						},
					},
				})
			end
		end)

		local result
		fields.get_edit_fields("KAN", "KAN-1", function(loaded)
			result = loaded
		end)
		request:revert()

		assert.same({ { id = "3", name = "Sprint 3" } }, result.customfield_10020.options)
	end)

	it("parses typed and default values", function()
		local options = { { id = "1", name = "Platform" }, { id = "2", name = "Web" } }
		for _, case in ipairs({
			{ { kind = "select", options = options }, "platform", { label = "Platform", value = { id = "1" } } },
			{ { kind = "select", options = options }, { "Platform", "Web" } },
			{
				{ kind = "multi_select", options = options },
				{ "Platform", "Web" },
				{ label = "Platform, Web", value = { { id = "1" }, { id = "2" } } },
			},
			{ { kind = "multi_select", options = options }, { "Platform", "Mobile" } },
			{ { kind = "labels" }, { "one", "two" }, { label = "one, two", value = { "one", "two" } } },
			{ { kind = "labels" }, {} },
			{ { kind = "number" }, "3", { label = "3", value = 3 } },
			{ { kind = "number" }, "three" },
			{ { kind = "date" }, "2027-01-02", { label = "2027-01-02", value = "2027-01-02" } },
			{ { kind = "date" }, "tomorrow" },
			{ { kind = "text" }, "hello", { label = "hello", value = "hello" } },
		}) do
			assert.same(case[3], field_input.parse(case[1], case[2]))
		end
	end)
end)
