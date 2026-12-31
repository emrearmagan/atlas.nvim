local api = require("atlas.pulls.providers.forge.forgejo.api")
local pipelines = require("atlas.pulls.providers.forge.forgejo.api.pipelines")
local service = require("atlas.providers.forge.forgejo.api")

describe("Forgejo pulls", function()
	it("preserves multiline pending comments on either side of the diff", function()
		local request = stub(service, "request", function(_, _, data, done)
			done({
				id = 12,
				path = data.path,
				position = data.new_position,
				original_position = data.old_position,
				extra_lines_count = data.extra_lines_count,
			}, nil)
			return { cancel = function() end }
		end)
		local pr = {
			id = 3,
			repo_full_name = "owner/repo",
			repo = { owner = "owner", repo_name = "repo" },
			source = { commit_hash = "abc" },
		}
		for _, side in ipairs({ "to", "from" }) do
			local created
			api.reviews.add(
				pr,
				"Range",
				{ path = "init.lua", ["start_" .. side] = 2, [side] = 4 },
				{ pending = true, review = { id = 8, pending = true } },
				function(value)
					created = value
				end
			)

			assert.stub(request).was.called_with("POST", "/repos/owner/repo/pulls/3/reviews/8/comments", {
				body = "Range",
				path = "init.lua",
				[side == "to" and "new_position" or "old_position"] = 2,
				extra_lines_count = 2,
			}, match._, match._)
			assert.is_true(created.pending)
			assert.equal(2, created.inline["start_" .. side])
			assert.equal(4, created.inline[side])
		end
	end)

	it("resolves a displayed Actions run number to its internal ID for cancellation", function()
		stub(service, "base_url", "https://git.example")
		local request = stub(service, "request", function(method, _, _, done)
			if method == "GET" then
				done({ workflow_runs = { { id = 900, index_in_repo = 42, commit_sha = "abc" } } }, nil)
			else
				done({}, nil)
			end
			return { cancel = function() end }
		end)
		local pr = { repo_full_name = "owner/repo", source = { commit_hash = "abc" } }
		local pipeline = {
			id = "42",
			name = "Actions run #42",
			state = "INPROGRESS",
			url = "https://git.example/owner/repo/actions/runs/42",
			stages = {},
		}

		---@diagnostic disable-next-line: missing-fields
		pipelines.cancel({ repo_full_name = pr.repo_full_name, target = pr }, pipeline, function() end)

		local runs = "/repos/owner/repo/actions/runs?head_sha=abc&limit=1&run_number=42"
		assert.stub(request).was.called(2)
		assert.stub(request).was.called_with("GET", runs, nil, match._, match._)
		assert.stub(request).was.called_with("POST", "/repos/owner/repo/actions/runs/900/cancel", nil, match._, match._)
	end)
end)
