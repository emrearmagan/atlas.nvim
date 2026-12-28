local client = require("atlas.providers.azure.client")
local issues = require("atlas.issues.providers.azure.api.issues")
local references = require("atlas.completion.references")
local requests = require("atlas.core.requests")

---@param project string|nil
---@param top integer
---@param condition string|nil
---@param done fun(items: AtlasCompletionItem[]|nil, err: string|nil)
local function fetch(project, top, condition, done)
	local endpoint = (project and "/" .. client.url_encode(project) or "")
		.. "/_apis/wit/wiql"
		.. client.build_query({ ["$top"] = top })
	local conditions = {}
	if project then
		conditions[#conditions + 1] = "[System.TeamProject] = @project"
	end
	conditions[#conditions + 1] = condition
	local query = "SELECT [System.Id] FROM WorkItems"
		.. (#conditions > 0 and " WHERE " .. table.concat(conditions, " AND ") or "")
		.. " ORDER BY [System.ChangedDate] DESC"

	local scope = requests.new()
	scope.run(function(callback)
		return client.request("POST", endpoint, { query = query }, callback, {
			action = "Complete work items",
			project = project,
		})
	end, function(result, err)
		if err then
			done(nil, err)
			return
		end

		local refs = {}
		for _, item in ipairs(result.workItems) do
			table.insert(refs, { key = tostring(item.id) })
		end
		if #refs == 0 then
			done({}, nil)
			return
		end

		scope.run(function(callback)
			return issues.fetch_by_refs(refs, {}, callback)
		end, function(items, items_err)
			if items_err then
				done(nil, items_err)
				return
			end

			local icons = require("atlas.ui.shared.icons")
			local completions = {}
			for _, item in ipairs(items) do
				local reference = "#" .. item.key
				local glyph, icon_hl = icons.get("issue")
				completions[#completions + 1] = {
					label = reference .. " " .. item.title,
					icon = glyph,
					icon_hl = icon_hl,
					insert_text = reference,
					filter_text = item.key .. " " .. item.title,
				}
			end
			done(completions, nil)
		end)
	end)
	return scope
end

---@type AtlasCompletionSource
return {
	triggers = { "#" },

	complete = function(context, query, done, request)
		local repository = context.repository or (context.pr and context.pr.repo_full_name)
		local project = context.project or (repository and repository:match("^([^/]+)/"))

		return references.complete({
			cache = client,
			key = "completion:workitems:" .. (project or ""),
			recent = function(fetched)
				return fetch(project, 50, nil, fetched)
			end,
			find = function(text)
				local condition = text:match("^%d+$") and "[System.Id] = " .. text
					or string.format("[System.Title] CONTAINS '%s'", text)
				return function(fetched)
					return fetch(project, 20, condition, fetched)
				end
			end,
		}, query, done, request)
	end,
}
