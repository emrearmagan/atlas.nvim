local client = require("atlas.providers.linear.client")
local issues = require("atlas.issues.providers.linear.api.issues")
local references = require("atlas.completion.references")

---@param filter table<string, any>
---@param search string|nil
---@param pagelen integer
---@return AtlasCompletionFetch
local function fetch(filter, search, pagelen)
	local view = { filter = filter, search = search, order_by = "updatedAt" }
	return function(done)
		return issues.list_issues(view, { pagelen = pagelen }, function(page, err)
			if err then
				done(nil, err)
				return
			end
			---@type AtlasCompletionItem[]
			local items = {}
			for _, issue in ipairs(page.items) do
				items[#items + 1] = {
					label = issue.key .. " " .. issue.title,
					icon = issue.icon.icon,
					icon_hl = issue.icon.hl_group,
					-- A bare `ROB-12` stays plain text; the linked form becomes an issue mention in Linear.
					insert_text = issue.url and string.format("[%s](%s)", issue.key, issue.url) or issue.key,
					filter_text = issue.key .. " " .. issue.title,
				}
			end
			done(items, nil)
		end)
	end
end

---@type AtlasCompletionSource
return {
	triggers = { "#" },

	complete = function(context, query, done, request)
		local team = context.project or (context.issue and context.issue.key:match("^(.+)%-%d+$"))
		if not team or team == "" then
			done(nil, "Linear issue completion requires a team")
			return nil
		end
		local filter = { team = { key = { eq = team } } }

		return references.complete({
			cache = client,
			key = "linear:completion:issues:" .. team,
			recent = fetch(filter, nil, 50),
			find = function(text)
				local prefix, number = text:match("^(%a[%w_]*)%-(%d+)$")
				number = tonumber(number or text:match("^%d+$"))
				if number then
					local key = prefix and prefix:upper() or team
					return fetch({ team = { key = { eq = key } }, number = { eq = number } }, nil, 1)
				end
				return fetch(filter, text, 20)
			end,
		}, query, done, request)
	end,
}
