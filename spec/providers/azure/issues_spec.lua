local client = require("atlas.providers.azure.client")

describe("Azure work items", function()
	before_each(function()
		stub(client, "get_cache")
	end)

	it("paginates work items in WIQL order and retains the query", function()
		local query = "SELECT [System.Id] FROM WorkItems WHERE [System.TeamProject] = @project"
		stub(client, "request", function(method, endpoint, payload, done)
			if method == "POST" then
				assert.same({ query = query }, payload)
				done({ queryType = "flat", workItems = { { id = 1 }, { id = 3 }, { id = 2 }, { id = 4 } } })
			else
				assert.is_truthy(endpoint:find("ids=3%%2C2"))
				assert.is_truthy(endpoint:find("fields=System.TeamProject%%2C"))
				done({
					value = {
						{ id = 2, fields = { ["System.TeamProject"] = "Platform" } },
						{ id = 3, fields = { ["System.TeamProject"] = "Platform" } },
					},
				})
			end
		end)
		local result
		require("atlas.issues.providers.azure.api.issues").list_issues(
			{ name = "Platform", project = "Platform", search = query },
			{ cursor = "1", pagelen = 2 },
			function(page, err)
				assert.is_nil(err)
				result = page
			end
		)
		assert.equal(query, result.query)
		assert.same({ "3", "2" }, { result.items[1].key, result.items[2].key })
		assert.equal("3", result.next_cursor)
		assert.equal(2, result.total_pages)
	end)

	it("resolves mentions across comment pages without changing editable text", function()
		local pages = 0
		stub(client, "request", function(_, endpoint, _, done)
			pages = pages + 1
			if pages == 1 then
				done({
					comments = { { id = 1, text = "Hi @<alice> and @<unknown>", format = "markdown" } },
					continuationToken = "next",
				})
			else
				assert.is_truthy(endpoint:find("continuationToken=next", 1, true))
				done({
					comments = {
						{
							id = 2,
							text = "Reply",
							format = "markdown",
							createdBy = { id = "alice", displayName = "Alice" },
						},
					},
				})
			end
		end)
		local result
		require("atlas.issues.providers.azure.api.comments").fetch_conversation(
			{ id = 42, key = "42", title = "Title", project = "Platform" },
			{},
			function(conversation, err)
				assert.is_nil(err)
				result = conversation
			end
		)
		assert.equal(2, pages)
		assert.equal(2, #result.comments)
		assert.same({}, result.activities)
		assert.equal("Hi @<alice> and @<unknown>", result.comments[1].body)
		assert.equal("Hi @Alice and @<unknown>", result.comments[1].body_display)
	end)

	it("converts HTML comments in parallel batches and keeps their order", function()
		local raw_comments = {}
		for id = 1, 12 do
			raw_comments[id] = { id = id, text = "<p>" .. id .. "</p>", format = "html" }
		end
		stub(client, "request", function(_, _, _, done)
			done({ comments = raw_comments })
		end)
		local conversions = {}
		stub(require("atlas.issues.providers.azure.markdown"), "to_markdown", function(text, _, done)
			conversions[#conversions + 1] = { text = text, done = done }
		end)
		local result
		require("atlas.issues.providers.azure.api.comments").fetch_conversation(
			{ id = 42, key = "42", title = "Title", project = "Platform" },
			{},
			function(conversation, err)
				assert.is_nil(err)
				result = conversation
			end
		)

		assert.equal(10, #conversions)
		for index = 10, 1, -1 do
			conversions[index].done("comment " .. index, "markdown")
		end
		assert.equal(12, #conversions)
		assert.is_nil(result)

		conversions[12].done("comment 12", "markdown")
		conversions[11].done("comment 11", "markdown")
		assert.equal(12, #result.comments)
		for index, comment in ipairs(result.comments) do
			assert.equal(tostring(index), comment.id)
			assert.equal("comment " .. index, comment.body)
			assert.equal("markdown", comment.body_format)
		end
	end)

	it("only switches the description format when a Markdown description is written", function()
		local payloads = {}
		stub(client, "request", function(_, _, payload, done)
			payloads[#payloads + 1] = payload
			done({}, nil)
		end)
		local api = require("atlas.issues.providers.azure.api.issues")
		local issue = { key = "42", title = "Title" }
		api.update(issue, { ["System.Title"] = "New title" }, function(ok)
			assert.is_true(ok)
		end, { format = "markdown" })
		assert.same({ { op = "add", path = "/fields/System.Title", value = "New title" } }, payloads[1])
		api.update(issue, { ["System.Description"] = "Body" }, function(ok)
			assert.is_true(ok)
		end, { format = "markdown" })
		assert.same({
			{ op = "add", path = "/fields/System.Description", value = "Body" },
			{ op = "add", path = "/multilineFieldsFormat/System.Description", value = "Markdown" },
		}, payloads[2])
	end)

	it("clears fields with replace because Azure ignores an empty add", function()
		local payloads = {}
		stub(client, "request", function(_, _, payload, done)
			payloads[#payloads + 1] = payload
			done({}, nil)
		end)
		local api = require("atlas.issues.providers.azure.api.issues")
		api.update({ key = "42", title = "Title" }, { ["System.Tags"] = "" }, function(ok)
			assert.is_true(ok)
		end)
		assert.same({ { op = "replace", path = "/fields/System.Tags", value = "" } }, payloads[1])
	end)
end)
