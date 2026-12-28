local client = require("atlas.providers.github.client")
local resolver = require("atlas.providers.github.resolve")
local repositories = require("atlas.providers.github.repositories")
local notifications = require("atlas.providers.github.notifications")
local users = require("atlas.providers.github.users")
local links = require("atlas.providers.github.links")

---@type AtlasProvider
return {
	id = "github",
	name = "GitHub",
	hostname = client.hostname,
	resolver = resolver,
	domains = {
		pulls = {
			module = "atlas.pulls.providers.github",
			icon = { icon = "", hl_group = "AtlasGitHubTheme" },
			bookmark_key = "S",
		},
		issues = {
			module = "atlas.issues.providers.github",
			icon = { icon = "", hl_group = "AtlasGitHubTheme" },
			bookmark_key = "S",
		},
	},
	capabilities = {
		completion = require("atlas.providers.github.completion"),
		repository = repositories,
		notifications = notifications,
		users = users,
		images = { download = client.download_image, upload = client.upload_image },
		oauth = require("atlas.providers.github.oauth"),
		fetch_links = links.fetch,
	},
}
