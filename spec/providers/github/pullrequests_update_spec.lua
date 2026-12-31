local client = require("atlas.providers.github.client")
local api = require("atlas.pulls.providers.github.api.pullrequests")
local reviews = require("atlas.pulls.providers.github.api.reviews")

describe("github pull request updates", function()
	local calls

	before_each(function()
		calls = {}
		stub(client, "gh", function(args, callback)
			table.insert(calls, args)
			callback(nil, nil)
		end)
	end)

	it("runs gh pr edit with title, multiline body and empty body updates", function()
		local pr = { id = 42, repo_full_name = "owner/repo" }
		for index, case in ipairs({
			{ { title = "New title" }, "--title", "New title" },
			{ { body = "Line one\nLine two" }, "--body", "Line one\nLine two" },
			{ { body = "" }, "--body", "" },
		}) do
			local ok, err
			api.update_pr(pr, case[1], function(success, e)
				ok, err = success, e
			end)
			assert.is_true(ok)
			assert.is_nil(err)
			assert.same({ "pr", "edit", "42", "--repo", "owner/repo", case[2], case[3] }, calls[index])
		end
		assert.equal(3, #calls)
	end)

	it("passes merge messages to gh", function()
		local pr = { id = 42, repo_full_name = "owner/repo" }
		for index, case in ipairs({ { method = "merge", body = "Body" }, { method = "squash", body = "" } }) do
			api.merge(pr, {
				method = case.method,
				delete_source_branch = true,
				subject = "Subject",
				body = case.body,
			}, function() end)
			assert.same({
				"pr",
				"merge",
				"42",
				"--repo",
				"owner/repo",
				"--" .. case.method,
				"--delete-branch",
				"--subject",
				"Subject",
				"--body",
				case.body,
			}, calls[index])
		end
	end)

	it("clears supplied empty selections and leaves omitted fields alone", function()
		local pr = { id = 42, repo_full_name = "owner/repo" }
		api.update_pr(pr, { labels = {} }, function() end)
		api.update_pr(pr, { assignees = {} }, function() end)

		assert.same({
			{ "api", "-X", "PATCH", "repos/owner/repo/issues/42", "-f", "labels[]" },
			{ "api", "-X", "PATCH", "repos/owner/repo/issues/42", "-f", "assignees[]" },
		}, calls)
	end)

	it("fetches current reviewers without requesting retained reviewers again", function()
		stub(reviews, "fetch_reviewers", function(_, opts, done)
			assert.is_true(opts.force_refresh)
			done({
				{ name = "Alice", username = "alice", role = "reviewer", decision = "approved" },
				{ name = "Bob", username = "bob", role = "reviewer", decision = "pending" },
				{ name = "Dan", username = "dan", role = "participant", decision = "reviewed" },
			}, nil)
		end)
		local pr = { id = 42, repo_full_name = "owner/repo" }
		local ok
		api.update_pr(pr, {
			reviewers = { { label = "@alice", provider_id = "alice" }, { label = "@carol", provider_id = "carol" } },
		}, function(success)
			ok = success
		end)

		assert.is_true(ok)
		assert.same({
			{ "pr", "edit", "42", "--repo", "owner/repo", "--add-reviewer", "carol", "--remove-reviewer", "bob" },
		}, calls)
	end)
end)
