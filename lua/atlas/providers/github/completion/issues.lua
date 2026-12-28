---@type AtlasCompletionSource
return require("atlas.providers.github.completion.references").source({
	name = "issues",
	label = "issues",
	qualifier = "is:issue",
	fragment = "... on Issue { number title state }",
	item = function(node, icons)
		local reference = "#" .. node.number
		local icon, icon_hl = icons.get(node.state == "CLOSED" and "success" or "issue")
		return {
			label = reference .. " " .. node.title,
			icon = icon,
			icon_hl = icon_hl,
			insert_text = reference,
			filter_text = node.number .. " " .. node.title,
		}
	end,
})
