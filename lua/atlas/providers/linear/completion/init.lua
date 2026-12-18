---@type table<string, AtlasCompletionSource>
return {
	users = require("atlas.providers.linear.completion.users"),
	issues = require("atlas.providers.linear.completion.issues"),
}
