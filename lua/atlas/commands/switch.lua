local icons = require("atlas.ui.shared.icons")
local issues_state = require("atlas.issues.state")
local issues_window = require("atlas.issues.ui.dashboard.window")
local notify = require("atlas.core.notify")
local profiles = require("atlas.providers.profiles")
local pulls_state = require("atlas.pulls.state")
local pulls_window = require("atlas.pulls.ui.dashboard.window")
local url = require("atlas.providers.url")

local M = {}

local DASHBOARDS = {
	{ domain = "pulls", state = pulls_state, window = pulls_window },
	{ domain = "issues", state = issues_state, window = issues_window },
}

---@param name string
local function switch(name)
	if not profiles.use(name) then
		notify.error("Unknown profile: " .. name, { vim_notify = true })
		return
	end
	notify.info("Profile: " .. name, { vim_notify = true })

	for _, dashboard in ipairs(DASHBOARDS) do
		if dashboard.window.buf() and dashboard.state.provider then
			require("atlas").open(dashboard.domain, dashboard.state.provider.id)
		end
	end
end

---@param target AtlasTarget
function M.target(target)
	local parsed = url.parse(target.url)
	local used = profiles.used(target.provider)
	local hosts = target.provider == "github" and require("atlas.providers.github.client").hostnames() or {}
	local found = nil

	for index, profile in ipairs(profiles.list(target.provider)) do
		local address = hosts[index] and "https://" .. hosts[index] or profile.options.base_url
		local base = address and url.parse(address)

		if parsed and base and url.relative_path(parsed, base) then
			if profile.name == used then
				return
			end
			found = found or profile.name
		end
	end

	if found then
		switch(found)
	end
end

---@return { args: string[], description: string }[]
function M.choices()
	local choices = { { args = {}, description = "Pick a profile" } }
	for _, name in ipairs(profiles.names()) do
		table.insert(choices, { args = { name }, description = "Use the " .. name .. " profile" })
	end
	return choices
end

---@param arglead string
---@param args string[]
---@return string[]
function M.complete(arglead, args)
	if #args > 1 then
		return {}
	end
	return vim.tbl_filter(function(name)
		return vim.startswith(name, arglead)
	end, profiles.names())
end

---@param name string|nil
function M.run(name)
	if name then
		switch(name)
		return
	end

	local names = profiles.names()
	if #names == 0 then
		notify.warn("No profiles configured", { vim_notify = true })
		return
	end

	local active = profiles.active() or "default"
	require("atlas.ui.picker").select({
		title = "Switch profile:",
		items = names,
		initial_index = vim.fn.index(names, active) + 1,
		format_item = function(item)
			local marker = item == active and icons.get("dot") or " "
			return string.format("%s %s", marker, item), { { marker .. " ", "AtlasTextPositive" }, { item } }
		end,
		on_select = function(item)
			if item then
				switch(item)
			end
		end,
	})
end

return M
