local storage = require("atlas.core.storage")

describe("core.storage", function()
	describe("target", function()
		it("normalizes the pull request identity", function()
			local target = storage.target({
				host = "GitHub.com",
				repo_full_name = "Owner/Repo",
				kind = "pr",
				id = 2,
			})

			assert.are.same({
				ref = "github.com/owner/repo/pr-2",
				host = "github.com",
				repo_full_name = "owner/repo",
				kind = "pr",
				id = "2",
			}, target)
		end)

		it("keeps a branch in one folder", function()
			local target = storage.target({
				host = "github.com",
				repo_full_name = "owner/repo",
				kind = "branch",
				id = "feat/login",
			})

			assert.are.same({
				ref = "github.com/owner/repo/branch-feat%2Flogin",
				host = "github.com",
				repo_full_name = "owner/repo",
				kind = "branch",
				id = "feat/login",
			}, target)
		end)

		it("rejects targets that would leave the storage folder", function()
			for _, value in ipairs({
				{ host = "github.com", repo_full_name = "owner/../repo", kind = "pr", id = "2" },
				{ host = "github.com", repo_full_name = "owner/repo", kind = "pr", id = "../2" },
				{ host = "example.com/x", repo_full_name = "owner/repo", kind = "pr", id = "2" },
			}) do
				local target, err = storage.target(value)
				assert.is_nil(target)
				assert.are.equal("Invalid target", err)
			end
		end)
	end)

	describe("parse", function()
		it("reads a ref back into its target", function()
			local target = storage.parse("gitlab.com/group/sub/repo/pr-1")

			assert.are.equal("gitlab.com/group/sub/repo/pr-1", target and target.ref)
			assert.is_nil(storage.parse("https://github.com/owner/repo/pull/2"))
		end)

		it("reads a branch ref back into its branch", function()
			local target = storage.parse("github.com/owner/repo/branch-feat%2Flogin")

			assert.are.equal("branch", target and target.kind)
			assert.are.equal("feat/login", target and target.id)
		end)
	end)
end)
