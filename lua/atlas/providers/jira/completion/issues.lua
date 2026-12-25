local service = require("atlas.providers.jira.client")
local references = require("atlas.completion.references")

---@param project string
---@param jql string
---@param max_results integer
---@param done fun(items: AtlasCompletionItem[]|nil, err: string|nil)
local function fetch(project, jql, max_results, done)
	local is_server = service.is_server()
	local endpoint = is_server and "/search" or "/search/jql"
	local data = {
		jql = jql,
		fields = { "summary", "status" },
		maxResults = max_results,
	}
	return service.request("POST", endpoint, data, function(result, err)
		if err or not result then
			done(nil, err or "Unable to fetch Jira issues")
			return
		end

		local icons = require("atlas.ui.shared.icons")
		local status_icons = require("atlas.config").options.issues.jira.project_config.status_icons
		local base_url = service.base_url()
		local items = {}
		for _, item in ipairs(result.issues) do
			local status = item.fields.status
			local icon = status_icons[status.name] or status_icons[status.statusCategory.key] or icons.get("fallback")
			items[#items + 1] = {
				label = item.key .. " " .. item.fields.summary,
				icon = icon,
				icon_hl = status.statusCategory.key == "done" and "AtlasTextPositive" or "AtlasTextMuted",
				insert_text = is_server and item.key
					or string.format("[%s](%s/browse/%s)", item.key, base_url, item.key),
				filter_text = item.key .. " " .. item.fields.summary,
			}
		end
		done(items, nil)
	end, { action = "Complete issues", project = project })
end

---@type AtlasCompletionSource
return {
	triggers = { "#" },

	complete = function(context, query, done, request)
		local project = context.project or (context.issue and context.issue.key:match("^([^-]+)-"))
		if not project or project == "" then
			done(nil, "Jira issue completion requires a project")
			return
		end

		return references.complete({
			cache = service,
			key = "jira:completion:issues:" .. project,
			recent = function(fetched)
				return fetch(project, string.format('project = "%s" ORDER BY updated DESC', project), 100, fetched)
			end,
			find = function(text)
				local key = text:match("^%d+$") and project .. "-" .. text or text:match("^%a[%w_]*%-%d+$")
				local jql = key and string.format('key = "%s"', key:upper())
					or string.format('project = "%s" AND summary ~ "%s*" ORDER BY updated DESC', project, text)
				return function(fetched)
					return fetch(project, jql, 20, fetched)
				end
			end,
		}, query, done, request)
	end,
}
