local client = require("atlas.providers.github.client")
local issue_mapper = require("atlas.issues.providers.github.api.mapper")
local references = require("atlas.completion.references")

local M = {}

local SEARCH_QUERY = [[
query($search: String!, $first: Int!) {
  search(query: $search, type: ISSUE, first: $first) {
    nodes {
      %s
    }
  }
}
]]

local NUMBER_QUERY = [[
query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) {
    issueOrPullRequest(number: $number) {
      %s
    }
  }
}
]]

---@class AtlasGithubReferenceKind
---@field name string
---@field label string
---@field qualifier string
---@field fragment string
---@field item fun(node: table, icons: table): AtlasCompletionItem

---@param kind AtlasGithubReferenceKind
---@param nodes table[]
---@return AtlasCompletionItem[]
local function to_items(kind, nodes)
	local icons = require("atlas.ui.shared.icons")
	local items = {}
	for _, node in ipairs(nodes) do
		if node.number then
			items[#items + 1] = kind.item(node, icons)
		end
	end
	return items
end

---@param kind AtlasGithubReferenceKind
---@param repository string
---@param search_text string
---@param first integer
---@param done fun(items: AtlasCompletionItem[]|nil, err: string|nil)
local function search(kind, repository, search_text, first, done)
	local args = {
		"api",
		"graphql",
		"-f",
		"query=" .. SEARCH_QUERY:format(kind.fragment),
		"-f",
		"search=repo:" .. repository .. " " .. kind.qualifier .. " " .. search_text,
		"-F",
		"first=" .. first,
	}
	return client.gh(args, function(result, err)
		if err or not result then
			done(nil, err or ("Unable to fetch GitHub " .. kind.label))
			return
		end
		done(to_items(kind, result.data.search.nodes), nil)
	end, { action = "Complete " .. kind.label, repo = repository })
end

---@param kind AtlasGithubReferenceKind
---@param repository string
---@param number string
---@param done fun(items: AtlasCompletionItem[]|nil, err: string|nil)
local function lookup(kind, repository, number, done)
	local owner, name = repository:match("^([^/]+)/(.+)$")
	local args = {
		"api",
		"graphql",
		"-f",
		"query=" .. NUMBER_QUERY:format(kind.fragment),
		"-f",
		"owner=" .. owner,
		"-f",
		"name=" .. name,
		"-F",
		"number=" .. number,
	}
	return client.gh(args, function(result, err)
		if err or not result then
			done(nil, err or ("Unable to fetch GitHub " .. kind.label))
			return
		end
		local node = result.data.repository.issueOrPullRequest
		done(to_items(kind, { node or {} }), nil)
	end, { action = "Complete " .. kind.label, repo = repository, number = number })
end

---@param kind AtlasGithubReferenceKind
---@return AtlasCompletionSource
function M.source(kind)
	return {
		triggers = { "#" },

		complete = function(context, query, done, request)
			local repository = context.repository
				or (context.pr and context.pr.repo_full_name)
				or (context.issue and issue_mapper.parse_key(context.issue.key))
			if not repository or repository == "" then
				done(nil, "GitHub " .. kind.label .. " completion requires a repository")
				return
			end

			return references.complete({
				cache = client,
				key = "github:completion:" .. kind.name .. ":" .. repository,
				recent = function(fetched)
					return search(kind, repository, "sort:updated-desc", 100, fetched)
				end,
				find = function(text)
					if text:match("^%d+$") then
						return function(fetched)
							return lookup(kind, repository, text, fetched)
						end
					end
					return function(fetched)
						return search(kind, repository, 'in:title "' .. text .. '"', 20, fetched)
					end
				end,
			}, query, done, request)
		end,
	}
end

return M
