local client = require("atlas.providers.github.client")
local issue_mapper = require("atlas.issues.providers.github.api.mapper")
local requests = require("atlas.core.requests")

local M = {}

M.SEARCH_DELAY_MS = 200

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

---@param key string
---@param fetch fun(done: fun(items: AtlasCompletionItem[]|nil, err: string|nil)): { cancel: fun() }|nil
---@param done fun(items: AtlasCompletionItem[]|nil, err: string|nil)
local function cached(key, fetch, done)
	local items, found = client.get_cache(key)
	if found then
		done(items, nil)
		return nil
	end
	return fetch(function(result, err)
		if result then
			client.set_cache(key, result)
		end
		done(result, err)
	end)
end

---@param found AtlasCompletionItem[]
---@param recent AtlasCompletionItem[]
---@return AtlasCompletionItem[]
local function merge(found, recent)
	local seen, items = {}, {}
	for _, list in ipairs({ found, recent }) do
		for _, item in ipairs(list) do
			if not seen[item.insert_text] then
				seen[item.insert_text] = true
				items[#items + 1] = item
			end
		end
	end
	return items
end

---@param kind AtlasGithubReferenceKind
---@return AtlasCompletionSource
function M.source(kind)
	return {
		triggers = { "#" },

		complete = function(context, query, done)
			local repository = context.repository
				or (context.pr and context.pr.repo_full_name)
				or (context.issue and issue_mapper.parse_key(context.issue.key))
			if not repository or repository == "" then
				done(nil, "GitHub " .. kind.label .. " completion requires a repository")
				return
			end

			local key = "github:completion:" .. kind.name .. ":" .. repository
			local function recent(callback)
				return cached(key, function(fetched)
					return search(kind, repository, "sort:updated-desc", 100, fetched)
				end, callback)
			end
			if query == "" then
				return recent(done)
			end

			local function find(callback)
				return cached(key .. ":" .. query:lower(), function(fetched)
					return requests.delay(M.SEARCH_DELAY_MS, function(delayed)
						if query:match("^%d+$") then
							return lookup(kind, repository, query, delayed)
						end
						return search(kind, repository, 'in:title "' .. query .. '"', 20, delayed)
					end, fetched)
				end, callback)
			end

			local scope = requests.new()
			scope.all({ recent = recent, found = find }, function(results, errors)
				if errors.recent then
					done(nil, errors.recent)
					return
				end
				done(merge(results.found or {}, results.recent), nil)
			end)
			return scope
		end,
	}
end

return M
