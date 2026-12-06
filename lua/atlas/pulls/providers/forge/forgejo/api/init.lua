local service = require("atlas.providers.forge.forgejo.api")
local mapper = require("atlas.pulls.providers.forge.api.mapper").new("forgejo")
local pullrequests = require("atlas.pulls.providers.forge.api.pullrequests").new(service, mapper)
local reviews = require("atlas.pulls.providers.forge.api.reviews").new(service, mapper)

return {
	checks = require("atlas.pulls.providers.forge.api.checks").new(service),
	comments = require("atlas.pulls.providers.forge.api.comments").new(service, mapper, pullrequests, reviews),
	commits = require("atlas.pulls.providers.forge.api.commits").new(service),
	files = require("atlas.pulls.providers.forge.api.files").new(service),
	mapper = mapper,
	pullrequests = pullrequests,
	reviews = reviews,
}
