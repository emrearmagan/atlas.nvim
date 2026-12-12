local config = require("atlas.config")

local M = {}

---@class AtlasProviderProfile
---@field name "default"|string
---@field options table

---@type string|nil
local active = nil

---@param id AtlasProviderId
---@return table|nil
local function provider(id)
	local options = config.options.providers and config.options.providers[id]
	return type(options) == "table" and options or nil
end

---@param id AtlasProviderId
---@return table|nil
local function active_profile(id)
	local options = provider(id)
	local profile = options and active and (options.profiles or {})[active]
	return type(profile) == "table" and profile or nil
end

---@param id AtlasProviderId
---@return AtlasProviderProfile[]
function M.list(id)
	local options = provider(id)
	if not options then
		return {}
	end

	local names = {}
	for name, profile in pairs(options.profiles or {}) do
		if type(profile) == "table" then
			table.insert(names, name)
		end
	end
	table.sort(names)
	local list = { { name = "default", options = options } }
	for _, name in ipairs(names) do
		table.insert(list, { name = name, options = options.profiles[name] })
	end
	return list
end

---@return string[] names "default" first, then the profiles of all providers; empty without profiles.
function M.names()
	local seen = {}
	for _, options in pairs(config.options.providers or {}) do
		for name, profile in pairs(type(options) == "table" and options.profiles or {}) do
			if type(profile) == "table" then
				seen[name] = true
			end
		end
	end

	local names = vim.tbl_keys(seen)
	if #names == 0 then
		return {}
	end
	table.sort(names)
	table.insert(names, 1, "default")
	return names
end

---@return string|nil
function M.active()
	return active
end

---@param id AtlasProviderId
---@return "default"|string name The profile whose options the provider uses.
function M.used(id)
	return active_profile(id) and active or "default"
end

---@param name "default"|string
---@return boolean
function M.use(name)
	if name ~= "default" and not vim.tbl_contains(M.names(), name) then
		return false
	end
	active = name ~= "default" and name or nil
	return true
end

---@param id AtlasProviderId
---@return table|nil
function M.options(id)
	return active_profile(id) or provider(id)
end

return M
