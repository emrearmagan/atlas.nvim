---@type AtlasCompletionSource
return require("atlas.providers.gitlab.completion.references").source({
	name = "issues",
	label = "issues",
	field = "issues",
	fields = "iid title state",
	iid_argument = "iid: $iid",
	triggers = { "#" },
	item = function(node, icons)
		local reference = "#" .. node.iid
		local glyph, icon_hl = icons.get(node.state == "closed" and "success" or "issue")
		return {
			label = reference .. " " .. node.title,
			icon = glyph,
			icon_hl = icon_hl,
			insert_text = reference,
			filter_text = node.iid .. " " .. node.title,
		}
	end,
})
