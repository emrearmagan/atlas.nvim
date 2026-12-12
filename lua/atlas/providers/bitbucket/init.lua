local client = require("atlas.providers.bitbucket.client")
local resolver = require("atlas.providers.bitbucket.resolve")
local repositories = require("atlas.providers.bitbucket.repositories")
local users = require("atlas.providers.bitbucket.users")

---@type AtlasProvider
return {
	id = "bitbucket",
	name = "Bitbucket",
	hostname = function()
		return "bitbucket.org"
	end,
	resolver = resolver,
	domains = {
		pulls = {
			module = "atlas.pulls.providers.bitbucket",
			icon = { icon = "", hl_group = "AtlasBitbucketTheme" },
			bookmark_key = "S",
		},
	},
	capabilities = {
		repository = repositories,
		-- notifications = nil,
		users = users,
		images = { download = client.download_image },
		completion = require("atlas.providers.bitbucket.completion"),
		fetch_links = function(_, pr, _, on_done)
			local jira = require("atlas.providers.jira.links")
			on_done(jira.resolve(pr.title, pr.source and pr.source.branch), nil)
		end,
	},
}
