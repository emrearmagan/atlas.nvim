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

	it("uses an icon header and no wide min_width in every layout", function()
		for _, name in ipairs({ "compact", "plain", "grouped" }) do
			local layout = require("atlas.pulls.ui.layouts." .. name)
			for _, provider_name in ipairs({ "github", "gitlab" }) do
				local column
				for _, col in ipairs(layout[provider_name].columns) do
					if col.key == "reviewers" then
						column = col
					end
				end

				assert.is_truthy(column)
				assert.not_equal("Reviewers", column.name)
				assert.not_equal(12, column.min_width)
			end
		end
	end)
end)
