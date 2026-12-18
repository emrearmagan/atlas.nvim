local client = require("atlas.providers.linear.client")
local resolver = require("atlas.providers.linear.resolve")
local users = require("atlas.providers.linear.users")
local links = require("atlas.providers.linear.links")
local notifications = require("atlas.providers.linear.notifications")

---@type AtlasProvider
return {
	id = "linear",
	name = "Linear",
	hostname = function()
		return "linear.app"
	end,
	resolver = resolver,
	domains = {
		issues = {
			module = "atlas.issues.providers.linear",
			icon = { icon = "◩", hl_group = "AtlasLinearTheme" },
			bookmark_key = "S",
			bookmark_label = "Search",
		},
	},
	capabilities = {
		-- repository = nil,
		notifications = notifications,
		users = users,
		images = { download = client.download_image, upload = client.upload_image },
		completion = require("atlas.providers.linear.completion"),
		fetch_links = links.fetch,
	},
}
