local M = {}

local config = require("atlas.config")
local url = require("atlas.providers.url")

---True when the value is a bare key whose prefix is a Linear team key already in the cache; never sends a request.
---@param value string
---@return boolean
function M.owns_key(value)
	if config.provider_options("linear") == nil then
		return false
	end
	local prefix = value:upper():match("^([A-Z][A-Z0-9_]*)%-%d+$")
	for _, team in ipairs(require("atlas.issues.providers.linear.api.metadata").cached_teams() or {}) do
		if type(team.key) == "string" and team.key:upper() == prefix then
			return true
		end
	end
	return false
end

---@param value string
---@param parsed AtlasParsedUrl|nil
---@return AtlasTarget|nil, string|nil
function M.resolve(value, parsed)
	local reference = value:upper():match("^([A-Z][A-Z0-9_]*%-%d+)$")
	if reference then
		-- Jira resolves bare keys first when it is configured; Linear gets the ones Jira leaves.
		if config.provider_options("linear") == nil then
			return nil, "An issue key needs providers.jira.base_url or providers.linear"
		end
		return {
			provider = "linear",
			domain = "issues",
			entity = "issue",
			host = "linear.app",
			id = reference,
			url = reference,
		}
	end

	if parsed == nil or parsed.host ~= "linear.app" or parsed.remote then
		return nil, nil
	end

	local issue_key, tail = parsed.path:match("^/[^/]+/issue/([A-Za-z][A-Za-z0-9_]*%-%d+)(.*)$")
	if issue_key == nil or not url.valid_tail(tail) then
		return nil, "Unsupported Linear URL. Expected a /workspace/issue/KEY issue URL"
	end

	return {
		provider = "linear",
		domain = "issues",
		entity = "issue",
		url = value,
		host = parsed.host,
		id = issue_key:upper(),
	}
end

return M
