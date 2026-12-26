---Builds hierarchical cache keys.
---Key shape: provider[:host]:class[:resource_id]:
---The class segment groups keys by data kind, for example "projects".
---Invalidation clears by prefix, so every key ends with a colon.

local M = {}

---@param provider string
---@param host string|nil
---@param class string
---@param resource_id string|number|nil
---@return string
function M.resource_prefix(provider, host, class, resource_id)
	local parts = { provider }
	if host and host ~= "" then
		table.insert(parts, host)
	end
	table.insert(parts, class)
	if resource_id ~= nil and tostring(resource_id) ~= "" then
		table.insert(parts, tostring(resource_id))
	end
	return table.concat(parts, ":") .. ":"
end

---@param provider string
---@param host string|nil
---@param class string
---@return string
function M.class_prefix(provider, host, class)
	return M.resource_prefix(provider, host, class, nil)
end

---@param key string
---@param prefix string
---@return boolean
function M.matches(key, prefix)
	return key:sub(1, #prefix) == prefix
end

return M
