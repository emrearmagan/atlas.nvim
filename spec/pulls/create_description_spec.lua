local config = require("atlas.config")
local git = require("atlas.core.git")
local description = require("atlas.pulls.editor.create.description")

describe("pulls.editor.create.description", function()
	---@param options AtlasPullsDescriptionConfig
	---@param repository { provider: string, url: string }
	---@param commits { short_hash: string, subject: string }[]
	---@param diffstat string[]
	---@return PullsCreateDescription
	local function build(options, repository, commits, diffstat)
		config.options = {
			pulls = {
				description = options,
				repo_config = { settings = { ["owner/repo"] = { pr_template = "" } } },
			},
			providers = { jira = { base_url = "https://jira.example.com", token = "token" } },
		}
		stub(git, "diff_revisions", function(_, _, _, done)
			done("base", "head")
		end)
		stub(git, "commits", function(_, _, done)
			done(commits)
		end)
		stub(git, "diff_stat", function(_, _, _, done)
			done(diffstat)
		end)

		repository.repo_full_name = "owner/repo"
		local result
		description.build("/repo", repository, "main", "feature/KAN-3-search", function(value)
			result = value
		end)
		vim.wait(0)
		return result
	end

	it("groups conventional commits into sections and links issues and Jira keys", function()
		local result = build(
			{ include_summary = false, include_commit_hashes = false, include_related = true, include_diffstat = true },
			{ provider = "github", url = "https://github.com/owner/repo" },
			{
				{ short_hash = "c3", subject = "[KAN-2] feat!: drop v1 endpoints" },
				{ short_hash = "b2", subject = "fix(KAN-1): handle empty results #12" },
				{ short_hash = "a1", subject = "feat(api): add search" },
			},
			{ " a.lua | 2 +-" }
		)

		local jira = "https://jira.example.com/browse/"
		assert.equal("[KAN-2] feat!: drop v1 endpoints", result.title)
		assert.equal(
			table.concat({
				"## Changes",
				"",
				"**Breaking changes**",
				"- [KAN-2](" .. jira .. "KAN-2) drop v1 endpoints",
				"",
				"**Features**",
				"- (api) add search",
				"",
				"**Fixes**",
				"- [KAN-1](" .. jira .. "KAN-1) handle empty results [#12](https://github.com/owner/repo/issues/12)",
				"",
				"## Related",
				"",
				"- [KAN-3](" .. jira .. "KAN-3)",
				"- [KAN-1](" .. jira .. "KAN-1)",
				"- [#12](https://github.com/owner/repo/issues/12)",
				"- [KAN-2](" .. jira .. "KAN-2)",
				"",
				"**Diffstat**",
				"",
				"```text",
				" a.lua | 2 +-",
				"```",
			}, "\n"),
			result.body
		)
	end)

	it("lists other commits with links to the commit on the provider", function()
		local result = build(
			{ include_summary = false, include_commit_hashes = true, include_related = false, include_diffstat = false },
			{ provider = "gitlab", url = "https://gitlab.com/group/repo" },
			{ { short_hash = "c3d4", subject = "Bump deps" }, { short_hash = "a1b2", subject = "Update readme" } },
			{}
		)

		assert.equal(
			"- [`a1b2`](https://gitlab.com/group/repo/-/commit/a1b2) Update readme\n"
				.. "- [`c3d4`](https://gitlab.com/group/repo/-/commit/c3d4) Bump deps",
			result.body
		)
	end)

	it("lets a generator change the title and body", function()
		local atlas_body
		local result = build({
			generate = function(pr, done)
				atlas_body = pr.body
				pr.title = "Search"
				pr.body = "Generated from " .. #pr.commits .. " commit"
				done()
			end,
		}, { provider = "github", url = "https://github.com/owner/repo" }, {
			{ short_hash = "a1", subject = "feat: add search" },
		}, {})

		assert.equal("## Changes\n\n- add search", atlas_body)
		assert.equal("Search", result.title)
		assert.equal("Generated from 1 commit", result.body)
	end)
end)
