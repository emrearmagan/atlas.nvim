local service = require("atlas.providers.bitbucket.client")
local references = require("atlas.completion.references")
local utils = require("atlas.core.utils")

---@param repository string
---@param pagelen integer
---@param filter string|nil
---@param done fun(items: AtlasCompletionItem[]|nil, err: string|nil)
local function fetch(repository, pagelen, filter, done)
	local endpoint = string.format(
		"/repositories/%s/pullrequests?pagelen=%d&sort=-updated_on&state=OPEN&state=MERGED&state=DECLINED&state=SUPERSEDED&fields=values.id,values.title,values.state,values.draft",
		repository,
		pagelen
	) .. (filter and "&q=" .. utils.url_encode(filter) or "")
	return service.request("GET", endpoint, nil, function(result, err)
		if err or not result then
			done(nil, err or "Unable to fetch Bitbucket pull requests")
			return
		end

		local icons = require("atlas.ui.shared.icons")
		local items = {}
		for _, item in ipairs(result.values) do
			local reference = "#" .. item.id
			local icon = item.draft and "draft_pr" or "pr"
			if item.state == "MERGED" then
				icon = "merged_pr"
			elseif item.state == "DECLINED" or item.state == "SUPERSEDED" then
				icon = "declined_pr"
			end
			local glyph, icon_hl = icons.get(icon)
			items[#items + 1] = {
				label = reference .. " " .. item.title,
				icon = glyph,
				icon_hl = icon_hl,
				insert_text = "pull request " .. reference,
				filter_text = item.id .. " " .. item.title,
			}
		end
		done(items, nil)
	end, { action = "Complete pull requests", repo = repository })
end

---@type AtlasCompletionSource
return {
	triggers = { "#" },

	complete = function(context, query, done, request)
		local repository = context.repository or (context.pr and context.pr.repo_full_name)
		if not repository or repository == "" then
			done(nil, "Bitbucket pull request completion requires a repository")
			return
		end

		return references.complete({
			cache = service,
			key = "bitbucket:completion:pulls:" .. repository,
			recent = function(fetched)
				return fetch(repository, 50, nil, fetched)
			end,
			find = function(text)
				local filter = text:match("^%d+$") and "id = " .. text or string.format('title ~ "%s"', text)
				return function(fetched)
					return fetch(repository, 20, filter, fetched)
				end
			end,
		}, query, done, request)
	end,
}
