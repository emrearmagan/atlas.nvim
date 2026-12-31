local client = require("atlas.providers.github.client")
local reviews = require("atlas.pulls.providers.github.api.reviews")

local MODULE = "atlas.pulls.providers.github.api.pullrequests"

describe("github reviewer candidates", function()
	---@param collaborators table|nil
	---@param err string|nil
	---@param current table[]|nil
	---@return PullsReviewerCandidate[]|nil, string|nil
	local function fetch(collaborators, err, current)
		stub(client, "gh", function(_, callback)
			callback(collaborators, err)
		end)
		stub(reviews, "fetch_reviewers", function(_, _, done)
			done(current, nil)
		end)

		local reviewers, failure
		require(MODULE).fetch_reviewer_candidates(
			{ repo_slug = "owner/repo", pr = current and { id = 1 } or nil },
			function(items, fetch_err)
				reviewers, failure = items, fetch_err
			end
		)
		return reviewers, failure
	end

	it("selects current reviewers and adds the ones who are not collaborators", function()
		local reviewers = fetch({ { { login = "alice" }, { login = "bob" } } }, nil, {
			{ role = "reviewer", username = "bob" },
			{ role = "reviewer", username = "carol" },
			{ role = "author", username = "alice" },
		})

		assert.same({
			{ label = "@alice", provider_id = "alice", selected = false },
			{ label = "@bob", provider_id = "bob", selected = true },
			{ label = "@carol", provider_id = "carol", selected = true },
		}, reviewers)
	end)

	it("explains a missing push access instead of showing the raw error", function()
		local reviewers, err = fetch(nil, "gh: Must have push access to view repository collaborators. (HTTP 403)")

		assert.is_nil(reviewers)
		assert.equal("Reviewer suggestions require push access to owner/repo", err)
	end)
end)
