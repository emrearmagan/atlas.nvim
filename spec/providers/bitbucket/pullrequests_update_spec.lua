local api = require("atlas.pulls.providers.bitbucket.api.pullrequests")
local client = require("atlas.providers.bitbucket.client")

describe("bitbucket pull request updates", function()
	local calls

	before_each(function()
		calls = {}
		stub(client, "request", function(_, _, body, callback)
			table.insert(calls, body)
			callback({}, nil)
		end)
	end)

	it("combines the merge title and body", function()
		local pr = {
			id = 5,
			links = { merge = "https://api.bitbucket.org/2.0/repositories/ws/repo/pullrequests/5/merge" },
		}
		for index, case in ipairs({
			{ method = "merge", body = "Body", message = "Subject\n\nBody" },
			{ method = "squash", body = "", message = "Subject" },
		}) do
			api.merge(pr, {
				method = case.method,
				delete_source_branch = true,
				subject = "Subject",
				body = case.body,
			}, function() end)
			assert.same({
				close_source_branch = true,
				merge_strategy = case.method == "merge" and "merge_commit" or "squash",
				message = case.message,
			}, calls[index])
		end
	end)

	it("preserves explicit empty selections and false draft", function()
		local pr = { id = 5, links = { self = "url" } }

		api.update_pr(pr, { body = "", draft = false, reviewers = {} }, function(ok, err)
			assert.is_true(ok)
			assert.is_nil(err)
		end)
		api.update_pr(pr, { title = "New title" }, function() end)

		assert.same({
			{ description = "", draft = false, reviewers = {} },
			{ title = "New title" },
		}, calls)
	end)
end)
