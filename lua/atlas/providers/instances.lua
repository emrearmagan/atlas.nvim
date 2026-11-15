local config = require("atlas.config")

local M = {}

---@class AtlasProviderInstance
---@field name "default"|string
---@field options table

---@type table<AtlasProviderId, string>
local active = {}

---@param id AtlasProviderId
---@return table|nil
local function provider(id)
	local options = config.options.providers and config.options.providers[id]
	return type(options) == "table" and options or nil
end

---@param id AtlasProviderId
---@return AtlasProviderInstance[]
function M.list(id)
	local options = provider(id)
	if not options then
		return {}
	end

	local names = {}
	for name, instance in pairs(options.instances or {}) do
		if type(instance) == "table" then
			table.insert(names, name)
		end
	end
	table.sort(names)
	local list = { { name = "default", options = options } }
	for _, name in ipairs(names) do
		table.insert(list, { name = name, options = options.instances[name] })
	end
	return list
end

---@param id AtlasProviderId
---@return string|nil
function M.active(id)
	return active[id]
end

---@param id AtlasProviderId
---@param name "default"|string
---@return boolean
function M.use(id, name)
	for _, instance in ipairs(M.list(id)) do
		if instance.name == name then
			active[id] = name ~= "default" and name or nil
			return true
		end
	end
	return false
end

---@param id AtlasProviderId
---@return table|nil
function M.options(id)
	local options = provider(id)
	local instances = options and options.instances or {}
	return instances[active[id]] or options
end

return M
