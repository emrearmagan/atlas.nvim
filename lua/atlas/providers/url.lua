local M = {}

local config = require("atlas.config")
local instances = require("atlas.providers.instances")

---@class AtlasParsedUrl
---@field host string
---@field path string
---@field query string|nil
---@field remote boolean

---@param value string
---@return string
local function decode(value)
	return (value:gsub("%%(%x%x)", function(hex)
		return string.char(tonumber(hex, 16))
	end))
end

---@param host string
---@param path string
---@param remote boolean
---@param query string|nil
---@return AtlasParsedUrl
local function normalized(host, path, remote, query)
	return {
		host = host:lower(),
		path = decode(path):gsub("/+$", ""),
		query = query and decode(query),
		remote = remote,
	}
end

---@param value string
---@return AtlasParsedUrl|nil, string|nil
function M.parse(value)
	if value == "" then
		return nil, "Missing URL"
	end

	local ssh_host, ssh_path = value:match("^[^/@:]+@([^/:]+):(.+)$")
	if ssh_host then
		return normalized(ssh_host, "/" .. ssh_path:gsub("^/+", ""), true)
	end

	local scheme, authority, path = value:match("^([%a][%w+.-]*)://([^/?#]+)([^?#]*)")
	scheme = scheme and scheme:lower()
	if scheme ~= "http" and scheme ~= "https" and scheme ~= "ssh" and scheme ~= "git" then
		return nil, "Expected an http(s) URL or Git remote"
	end
	local host = authority:match("@(.+)$") or authority
	if scheme == "ssh" then
		host = host:gsub(":%d+$", "")
	end
	local remote = scheme == "ssh" or scheme == "git" or path:match("%.git/*$") ~= nil
	return normalized(host, path, remote, value:match("%?([^#]*)"))
end

---@param provider AtlasProviderId
---@return AtlasParsedUrl|nil
function M.configured_base(provider)
	local base_url = (config.provider_options(provider) or {}).base_url
	if type(base_url) ~= "string" then
		return nil
	end
	return M.parse(base_url)
end

---@param provider AtlasProviderId
---@return AtlasParsedUrl[]
function M.configured_bases(provider)
	local bases = {}
	for _, instance in ipairs(instances.list(provider)) do
		local base = instance.options.base_url and M.parse(instance.options.base_url)
		if base then
			table.insert(bases, base)
		end
	end
	return bases
end

---@param parsed AtlasParsedUrl
---@param base AtlasParsedUrl|nil
---@return string|nil
function M.relative_path(parsed, base)
	if base == nil or parsed.host ~= base.host then
		return nil
	end
	if base.path == "" then
		return parsed.path
	end
	if parsed.path == base.path then
		return ""
	end
	if parsed.path:sub(1, #base.path + 1) == base.path .. "/" then
		return parsed.path:sub(#base.path + 1)
	end
	return nil
end

---@param tail string|nil
---@return boolean
function M.valid_tail(tail)
	return tail == nil or tail == "" or tail:sub(1, 1) == "/"
end

---@param provider AtlasProviderId
---@param host string
---@return string
function M.base_url(provider, host)
	for _, instance in ipairs(instances.list(provider)) do
		local configured = (instance.options.base_url or ""):gsub("/+$", "")
		local base = configured ~= "" and M.parse(configured)
		if base and base.host == host then
			return configured
		end
	end
	return "https://" .. host
end

return M
