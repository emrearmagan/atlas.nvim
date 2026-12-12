local icons = require("atlas.ui.shared.icons")
local instances = require("atlas.providers.instances")
local issues_state = require("atlas.issues.state")
local issues_window = require("atlas.issues.ui.dashboard.window")
local notify = require("atlas.core.notify")
local providers = require("atlas.providers")
local pulls_state = require("atlas.pulls.state")
local pulls_window = require("atlas.pulls.ui.dashboard.window")
local url = require("atlas.providers.url")

local M = {}

local DASHBOARDS = {
	{ domain = "pulls", state = pulls_state, window = pulls_window },
	{ domain = "issues", state = issues_state, window = issues_window },
}

---@param id AtlasProviderId
---@return string[]
local function names(id)
	local list = instances.list(id)
	if #list < 2 then
		return {}
	end
	return vim.tbl_map(function(instance)
		return instance.name
	end, list)
end

---@return AtlasProviderId[]
local function switchable()
	local ids = {}
	for _, provider in ipairs(providers.list()) do
		if #names(provider.id) > 0 then
			table.insert(ids, provider.id)
		end
	end
	return ids
end

---@param id AtlasProviderId
---@param name string
local function switch(id, name)
	if not instances.use(id, name) then
		notify.error(string.format("Unknown %s instance: %s", providers[id].name, name), { vim_notify = true })
		return
	end
	notify.info(string.format("%s: %s", providers[id].name, name), { vim_notify = true })

	for _, dashboard in ipairs(DASHBOARDS) do
		if dashboard.window.buf() and dashboard.state.provider and dashboard.state.provider.id == id then
			require("atlas").open(dashboard.domain, id)
		end
	end
end

---@param target AtlasTarget
function M.target(target)
	local parsed = url.parse(target.url)
	local active = instances.active(target.provider) or "default"
	local hosts = target.provider == "github" and require("atlas.providers.github.client").hostnames() or {}
	local found = nil

	for index, instance in ipairs(instances.list(target.provider)) do
		local address = hosts[index] and "https://" .. hosts[index] or instance.options.base_url
		local base = address and url.parse(address)

		if parsed and base and url.relative_path(parsed, base) then
			if instance.name == active then
				return
			end
			found = found or instance.name
		end
	end

	if found then
		switch(target.provider, found)
	end
end

---@return { args: string[], description: string }[]
function M.choices()
	local choices = { { args = {}, description = "Pick a provider instance" } }
	for _, id in ipairs(switchable()) do
		for _, name in ipairs(names(id)) do
			local description = string.format("Use %s %s", providers[id].name, name)
			table.insert(choices, { args = { id, name }, description = description })
		end
	end
	return choices
end

---@param arglead string
---@param args string[]
---@return string[]
function M.complete(arglead, args)
	local options = #args == 1 and switchable() or #args == 2 and names(args[1]:lower()) or {}
	return vim.tbl_filter(function(option)
		return vim.startswith(option, arglead)
	end, options)
end

---@param id string|nil
---@param name string|nil
---@return boolean|nil
function M.run(id, name)
	if id and not vim.tbl_contains(switchable(), id) then
		return false
	end
	if id and name then
		switch(id, name)
		return
	end

	local items, initial_index = {}, nil
	for _, provider_id in ipairs(id and { id } or switchable()) do
		for _, instance in ipairs(instances.list(provider_id)) do
			local active = (instances.active(provider_id) or "default") == instance.name
			table.insert(items, { provider = provider_id, instance = instance, active = active })
			initial_index = initial_index or (active and #items or nil)
		end
	end
	if #items == 0 then
		notify.warn("No provider instances configured", { vim_notify = true })
		return
	end

	require("atlas.ui.picker").select({
		title = "Switch instance:",
		items = items,
		initial_index = initial_index,
		format_item = function(item)
			local marker = item.active and icons.get("dot") or " "
			local label = providers[item.provider].name .. "  " .. item.instance.name
			local address = item.instance.options.base_url or item.instance.options.hostname or ""
			return string.format("%s %s  %s", marker, label, address),
				{ { marker .. " ", "AtlasTextPositive" }, { label }, { "  " .. address, "AtlasTextMuted" } }
		end,
		on_select = function(item)
			if item then
				switch(item.provider, item.instance.name)
			end
		end,
	})
end

return M
