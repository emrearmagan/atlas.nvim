local client = require("atlas.providers.azure.client")
local references = require("atlas.completion.references")

---@param items table[]
---@return AtlasCompletionItem[]
local function to_items(items)
	local icons = require("atlas.ui.shared.icons")
	local completions = {}
	for _, item in ipairs(items) do
		local icon = item.isDraft and "draft_pr" or "pr"
		if item.status == "completed" then
			icon = "merged_pr"
		elseif item.status == "abandoned" then
			icon = "declined_pr"
		end

		local reference = "!" .. item.pullRequestId
		local glyph, icon_hl = icons.get(icon)
		completions[#completions + 1] = {
			label = reference .. " " .. item.title,
			icon = glyph,
			icon_hl = icon_hl,
			insert_text = reference,
			filter_text = item.pullRequestId .. " " .. item.title,
		}
	end
	return completions
end

---@type AtlasCompletionSource
return {
	triggers = { "!" },

	complete = function(context, query, done, request)
		local repository = context.repository or (context.pr and context.pr.repo_full_name)
		local project, repo = (repository or ""):match("^([^/]+)/(.+)$")
		project = project or context.project
		if not project then
			done(nil, "Azure pull request completion requires a project")
			return nil
		end

		local base = "/" .. client.url_encode(project) .. "/_apis/git/"
		local ctx = { action = "Complete pull requests", project = project }
		return references.complete({
			cache = client,
			key = "completion:pulls:" .. (repository or project),
			recent = function(fetched)
				local endpoint = base
					.. (repo and "repositories/" .. client.url_encode(repo) .. "/" or "")
					.. "pullrequests"
					.. client.build_query({ ["searchCriteria.status"] = "all", ["$top"] = 50 })
				return client.request("GET", endpoint, nil, function(result, err)
					fetched(not err and result and to_items(result.value) or nil, err)
				end, ctx)
			end,
			find = function(text)
				if not text:match("^%d+$") then
					return nil
				end
				return function(fetched)
					return client.request("GET", base .. "pullrequests/" .. text, nil, function(result, err)
						fetched(not err and result and to_items({ result }) or nil, err)
					end, ctx)
				end
			end,
		}, query, done, request)
	end,
}
