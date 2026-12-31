local client = require("atlas.providers.azure.client")
local issues_api = require("atlas.issues.providers.azure.api.issues")
local api = require("atlas.providers.azure.links")
local responses

local function work_item(id)
	return {
		key = tostring(id),
		title = "Item " .. id,
		url = "https://dev.azure.com/acme/Platform/_workitems/edit/" .. id,
	}
end

describe("Azure linked items", function()
	before_each(function()
		responses = {}
		stub(client, "request", function(_, endpoint, _, done)
			done(responses[endpoint], nil)
		end)
		stub(issues_api, "fetch_by_refs", function(refs, _, done)
			done(vim.tbl_map(function(ref)
				return work_item(ref.key)
			end, refs))
		end)
	end)

	it("maps work item relations, linked pull requests and hyperlinks", function()
		local items = "https://dev.azure.com/acme/_apis/wit/workItems/"
		responses["/_apis/wit/workitems/42?$expand=relations"] = {
			relations = {
				{ rel = "System.LinkTypes.Hierarchy-Reverse", url = items .. "1", attributes = { name = "Parent" } },
				{ rel = "System.LinkTypes.Hierarchy-Forward", url = items .. "2", attributes = { name = "Child" } },
				{
					rel = "System.LinkTypes.Dependency-Forward",
					url = items .. "3",
					attributes = { name = "Successor" },
				},
				{ rel = "System.LinkTypes.Remote.Related", url = "https://dev.azure.com/other/_apis/wit/workItems/9" },
				{
					rel = "ArtifactLink",
					url = "vstfs:///Git/PullRequestId/project-id%2Frepo-id%2F17",
					attributes = { name = "Pull Request" },
				},
				{ rel = "ArtifactLink", url = "vstfs:///Git/Ref/project-id%2Frepo-id%2FGBmain" },
				{ rel = "Hyperlink", url = "https://example.com/spec", attributes = { comment = "Spec" } },
			},
		}
		responses["/project-id/_apis/git/pullrequests/17"] = {
			pullRequestId = 17,
			title = "Fix login",
			sourceRefName = "refs/heads/fix-login",
			targetRefName = "refs/heads/main",
			repository = { id = "repo-id", name = "repo", project = { id = "project-id", name = "Platform" } },
		}

		local result
		---@diagnostic disable-next-line: missing-fields
		api.fetch("issue", { key = "42" }, nil, function(links, err)
			assert.is_nil(err)
			result = links
		end)

		assert.same(
			{ "parent", "child", "successor", "development", "linked" },
			vim.tbl_map(function(link)
				return link.relationship
			end, result)
		)
		assert.same(
			{ "1", "2", "3", "17", "https://example.com/spec" },
			vim.tbl_map(function(link)
				return link.key
			end, result)
		)
		assert.equal("Fix login", result[4].title)
		assert.equal("Spec", result[5].title)
	end)
end)
