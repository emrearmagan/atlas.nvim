local references = require("atlas.providers.forge.completion.references")

local M = {}

---@param service ForgeService
---@return table<string, AtlasCompletionSource>
function M.new(service)
	return {
		users = require("atlas.providers.forge.completion.users").new(service),
		issues = references.new(service, "issues"),
		pulls = references.new(service, "pulls"),
	}
end

return M
