local issues = require("atlas.issues.providers.linear.api.issues")

-- Linear writes issue references as `ROB-12`, so each team key seen also becomes a trigger next to `#`.
local triggers, teams = { "#" }, {}

---@type AtlasCompletionSource
return {
	triggers = triggers,

	complete = function(context, _, done)
		local team = context.project or (context.issue and context.issue.key:match("^(.+)%-%d+$"))
		if not team or team == "" then
			done(nil, "Linear issue completion requires a team")
			return nil
		end
		if not teams[team] then
			teams[team] = true
			triggers[#triggers + 1] = team .. "-"
		end

		local view = { filter = { team = { key = { eq = team } } }, order_by = "updatedAt" }
		return issues.list_issues(view, { pagelen = 50 }, function(page, err)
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
	end,
}
