local client = require("atlas.providers.gitlab.client")
local issue_mapper = require("atlas.issues.providers.gitlab.api.mapper")
local json = require("atlas.core.json")
local references = require("atlas.completion.references")

local M = {}

local QUERY = [[
query($path: ID!%s) {
  project(fullPath: $path) {
    %s(%s) {
      nodes { %s }
    }
  }
}
]]

---@class AtlasGitlabReferenceKind
---@field name string
---@field label string
---@field field string
---@field fields string
---@field iid_argument string
---@field triggers string[]
---@field item fun(node: table, icons: table): AtlasCompletionItem

---@param kind AtlasGitlabReferenceKind
---@param project string
---@param variables string
---@param arguments string
---@param values table
---@param done fun(items: AtlasCompletionItem[]|nil, err: string|nil)
local function fetch(kind, project, variables, arguments, values, done)
	local query = QUERY:format(variables, kind.field, arguments, kind.fields)
	return client.graphql(query, vim.tbl_extend("force", { path = project }, values), function(result, err)
		if err then
			done(nil, err)
			return
		end
		local data = result and json.nilify(result.project)
		if not data then
			done(nil, "Unable to fetch GitLab " .. kind.label)
			return
		end
		local icons = require("atlas.ui.shared.icons")
		local items = {}
		for _, node in ipairs(data[kind.field].nodes) do
			items[#items + 1] = kind.item(node, icons)
		end
		done(items, nil)
	end, { action = "Complete " .. kind.label, project_path = project })
end

---@param kind AtlasGitlabReferenceKind
---@return AtlasCompletionSource
function M.source(kind)
	return {
		triggers = kind.triggers,

		complete = function(context, query, done, request)
			local project = context.repository
				or (context.pr and context.pr.repo_full_name)
				or (context.issue and issue_mapper.parse_key(context.issue.key))
			if not project or project == "" then
				done(nil, "GitLab " .. kind.label .. " completion requires a project")
				return
			end

			return references.complete({
				cache = client,
				key = "gitlab:completion:" .. kind.name .. ":" .. project,
				recent = function(fetched)
					return fetch(kind, project, "", "first: 100, sort: UPDATED_DESC", {}, fetched)
				end,
				find = function(text)
					if text:match("^%d+$") then
						return function(fetched)
							return fetch(kind, project, ", $iid: String!", kind.iid_argument, { iid = text }, fetched)
						end
					end
					return function(fetched)
						return fetch(
							kind,
							project,
							", $search: String!",
							"first: 20, sort: UPDATED_DESC, search: $search, in: [TITLE]",
							{ search = text },
							fetched
						)
					end
				end,
			}, query, done, request)
		end,
	}
end

return M
