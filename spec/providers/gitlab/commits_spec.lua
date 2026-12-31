local client = require("atlas.providers.gitlab.client")
local api = require("atlas.pulls.providers.gitlab.api.changes")

describe("gitlab pulls.fetch_commits", function()
	it("keeps full commit messages and falls back to the title when absent", function()
		stub(client, "fetch_all_pages", function(endpoint, callback)
			assert.equal("/projects/group%2Fproject/merge_requests/12/commits", endpoint)
			callback({
				{
					id = "abc123def456",
					short_id = "abc123d",
					title = "Fix bug",
					message = "Fix bug\n\nThis explains why the fix is needed.\nSecond body line.",
					author_name = "Alice",
					authored_date = "2024-01-02T03:04:05Z",
				},
				{ id = "def456", title = "Title only" },
			}, nil)
		end)

		local commits
		---@diagnostic disable-next-line: missing-fields
		api.fetch_commits({ id = 12, repo_full_name = "group/project" }, nil, function(c)
			commits = c
		end)

		assert.equal(2, #commits)
		assert.equal("Fix bug\n\nThis explains why the fix is needed.\nSecond body line.", commits[1].message)
		assert.equal("abc123def456", commits[1].hash)
		assert.equal("abc123d", commits[1].short_hash)
		assert.equal("Title only", commits[2].message)
	end)
end)
