local M = {}

local config = require("atlas.config")
local url = require("atlas.providers.url")

---True when the value is a bare key whose prefix is in providers.linear.team_keys.
---@param value string
---@return boolean
function M.owns_key(value)
	local prefix = value:upper():match("^([A-Z][A-Z0-9_]*)%-%d+$")
	for _, key in ipairs((config.provider_options("linear") or {}).team_keys or {}) do
		if key:upper() == prefix then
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
		-- Bare keys are shared by every issue tracker: without Linear configured, leave them to the others.
		if config.provider_options("linear") == nil then
			return nil, nil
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
