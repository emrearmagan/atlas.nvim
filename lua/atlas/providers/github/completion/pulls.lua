---@type AtlasCompletionSource
return require("atlas.providers.github.completion.references").source({
	name = "pulls",
	label = "pull requests",
	qualifier = "is:pr",
	fragment = "... on PullRequest { number title state isDraft }",
	item = function(node, icons)
		local reference = "#" .. node.number
		local icon = node.isDraft and "draft_pr" or "pr"
		if node.state == "MERGED" then
			icon = "merged_pr"
		elseif node.state == "CLOSED" then
			icon = "declined_pr"
		end
		local glyph, icon_hl = icons.get(icon)
		return {
			label = reference .. " " .. node.title,
			icon = glyph,
			icon_hl = icon_hl,
			insert_text = reference,
			filter_text = node.number .. " " .. node.title,
		}
	end,
})
