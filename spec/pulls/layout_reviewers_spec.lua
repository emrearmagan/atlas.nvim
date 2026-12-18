local utils = require("atlas.pulls.ui.layouts.utils")

describe("pull list reviewers column", function()
	it("shows the approved count and approver handles", function()
		local text, hl = utils.reviewers({
			reviewers = {
				{ username = "alice", decision = "approved", role = "reviewer" },
				{ username = "bob", decision = "approved", role = "reviewer" },
				{ username = "carol", decision = "pending", role = "reviewer" },
				{ username = "dave", decision = "changes_requested", role = "reviewer" },
			},
		})

		assert.equal("2/4 @alice, @bob", text)
		assert.is_nil(hl)
	end)

	it("highlights a fully approved review set", function()
		local text, hl = utils.reviewers({
			reviewers = {
				{ username = "alice", decision = "approved", role = "reviewer" },
				{ username = "bob", decision = "approved", role = "reviewer" },
			},
		})

		assert.equal("2/2 @alice, @bob", text)
		assert.equal("AtlasTextPositive", hl)
	end)

	it("returns an empty muted cell when there are no reviewers", function()
		local text, hl = utils.reviewers({})

		assert.equal("", text)
		assert.equal("AtlasTextMuted", hl)
	end)

	it("falls back to the display name when a username is missing", function()
		local text = utils.reviewers({
			reviewers = { { name = "Alice", decision = "approved", role = "reviewer" } },
		})

		assert.equal("1/1 @Alice", text)
	end)
end)
