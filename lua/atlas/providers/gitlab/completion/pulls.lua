---@type AtlasCompletionSource
return require("atlas.providers.gitlab.completion.references").source({
	name = "pulls",
	label = "merge requests",
	field = "mergeRequests",
	fields = "iid title state draft",
	iid_argument = "iids: [$iid]",
	triggers = { "!" },
	item = function(node, icons)
		local reference = "!" .. node.iid
		local icon = node.draft and "draft_pr" or "pr"
		if node.state == "merged" then
			icon = "merged_pr"
		elseif node.state == "closed" then
			icon = "declined_pr"
		end
		local glyph, icon_hl = icons.get(icon)
		return {
			label = reference .. " " .. node.title,
			icon = glyph,
			icon_hl = icon_hl,
			insert_text = reference,
			filter_text = node.iid .. " " .. node.title,
		}
	end,
})
