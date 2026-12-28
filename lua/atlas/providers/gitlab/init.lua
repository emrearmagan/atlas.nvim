local url = require("atlas.providers.url")
local client = require("atlas.providers.gitlab.client")
local resolver = require("atlas.providers.gitlab.resolve")
local repositories = require("atlas.providers.gitlab.repositories")
local notifications = require("atlas.providers.gitlab.notifications")
local users = require("atlas.providers.gitlab.users")
local links = require("atlas.providers.gitlab.links")

---@type AtlasProvider
return {
	id = "gitlab",
	name = "GitLab",
	hostname = function()
		local base = url.configured_base("gitlab")
		return base and base.host or nil
	end,
	resolver = resolver,
	domains = {
		pulls = {
			module = "atlas.pulls.providers.gitlab",
			icon = { icon = "", hl_group = "AtlasGitLabTheme" },
			bookmark_key = "S",
		},
		issues = {
			module = "atlas.issues.providers.gitlab",
			icon = { icon = "", hl_group = "AtlasGitLabTheme" },
			bookmark_key = "S",
		},
	},
	capabilities = {
		completion = require("atlas.providers.gitlab.completion"),
		repository = repositories,
		notifications = notifications,
		users = users,
		images = { download = client.download_image, upload = client.upload_image },
		oauth = require("atlas.providers.gitlab.oauth"),
		fetch_links = links.fetch,
	},
}
