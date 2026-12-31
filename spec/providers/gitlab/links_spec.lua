local client = require("atlas.providers.gitlab.client")
local config = require("atlas.config")
local api = require("atlas.providers.gitlab.links")
local graphql_widgets, graphql_links

local function issue(iid, path)
	path = path or "other/repo"
	return {
		title = "Issue " .. iid,
		webUrl = "https://gitlab.example.com/gitlab/" .. path .. "/-/issues/" .. iid,
		reference = path .. "#" .. iid,
	}
end

describe("GitLab linked items", function()
	before_each(function()
		graphql_widgets, graphql_links = {}, {}
		---@diagnostic disable-next-line: missing-fields
		config.options = { providers = { jira = {} } }
		stub(client, "get_cache")
		stub(client, "graphql", function(query, variables, done)
			assert.same("group/repo", variables.path)
			if query:find("namespace(fullPath:", 1, true) then
				done({ namespace = { workItem = { widgets = graphql_widgets } } })
			else
				done({ project = { mergeRequest = { linkedWorkItems = graphql_links } } })
			end
		end)
	end)

	it("deduplicates closing and related issues across projects, preserving the closing relationship", function()
		graphql_links = {
			{ linkType = "CLOSES", workItem = issue(2) },
			{ linkType = "MENTIONED", workItem = issue(2) },
			{ linkType = "MENTIONED", workItem = issue(3) },
		}
		local result
		---@diagnostic disable-next-line: missing-fields
		api.fetch("pr", { repo_full_name = "group/repo", id = 7 }, nil, function(links, err)
			assert.is_nil(err)
			result = links
		end)
		assert.equal(2, #result)
		assert.equal("closes", result[1].relationship)
		assert.equal("other/repo#2", result[1].key)
		assert.equal("https://gitlab.example.com/gitlab/other/repo/-/issues/2", result[1].url)
		assert.equal("relates to", result[2].relationship)
	end)

	it("includes linked merge requests and typed issue relationships", function()
		local mr = {
			reference = "other/repo!5",
			title = "Implementation",
			webUrl = "https://gitlab.example.com/gitlab/other/repo/-/merge_requests/5",
		}
		graphql_widgets = {
			{
				closingMergeRequests = { nodes = { { mergeRequest = mr } } },
				relatedMergeRequests = { nodes = { mr } },
			},
			{ linkedItems = { nodes = { { linkType = "is_blocked_by", workItem = issue(4) } } } },
		}
		local result
		---@diagnostic disable-next-line: missing-fields
		api.fetch("issue", { key = "group/repo#1" }, nil, function(links)
			result = links
		end)
		assert.equal(2, #result)
		assert.equal("other/repo!5", result[1].key)
		assert.equal("closed by", result[1].relationship)
		assert.equal("blocked by", result[2].relationship)
	end)

	it("maps the parent and sub-issues, keeping a blocker that is also the parent", function()
		local blocker = issue(4, "group/repo")
		graphql_widgets = {
			{
				linkedItems = {
					nodes = {
						{ linkType = "is_blocked_by", workItem = blocker },
						{ linkType = "is_blocked_by", workItem = blocker },
					},
				},
			},
			{
				parent = blocker,
				children = { nodes = { issue(2, "group/repo"), issue(3, "group/repo") } },
			},
		}
		local result
		---@diagnostic disable-next-line: missing-fields
		api.fetch("issue", { key = "group/repo#1" }, nil, function(links, err)
			assert.is_nil(err)
			result = links
		end)
		assert.same(
			{ "blocked by", "parent", "sub-issue", "sub-issue" },
			vim.tbl_map(function(link)
				return link.relationship
			end, result)
		)
		assert.equal(result[1].url, result[2].url)
	end)

	it("maps external tracker issue keys using the configured Jira instance", function()
		config.options.providers.jira.base_url = "https://jira.example.com"
		graphql_links = {
			{ linkType = "MENTIONED", externalIssue = { reference = "PROJ-42", title = "Jira work" } },
			{ linkType = "MENTIONED", externalIssue = { reference = "P-1", title = "Single-letter project" } },
		}
		local result
		---@diagnostic disable-next-line: missing-fields
		api.fetch("pr", { repo_full_name = "group/repo", id = 7 }, nil, function(links)
			result = links
		end)
		assert.equal("PROJ-42", result[1].key)
		assert.equal("https://jira.example.com/browse/PROJ-42", result[1].url)
		assert.equal("https://jira.example.com/browse/P-1", result[2].url)
	end)
end)
