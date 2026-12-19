local M = {}

local help = require("atlas.ui.popups.help")
local resolver = require("atlas.core.keymaps")
local utils = require("atlas.ui.shared.utils")
local state = require("atlas.pulls.ui.detail.tabs.overview.state")

local registrations = {}

---@param action_id AtlasKeymapActionId
---@param map_item table
---@return table|nil
local function item(action_id, map_item)
	local keymap = resolver.resolve(action_id)
	if keymap == nil then
		return nil
	end
	map_item.key = keymap.key
	map_item.desc = keymap.desc
	return map_item
end

---@param buf integer
---@param refresh fun()
function M.setup(buf, refresh)
	local items = {}
	utils.insert_if(
		items,
		item("ui.toggle_description_mode", {
			index = 11,
			opts = { nowait = true, silent = true },
			callback = function()
				state.view_mode = state.view_mode == "raw" and "markdown" or "raw"
				refresh()
			end,
		})
	)
	utils.insert_if(
		items,
		item("ui.toggle_fold", {
			index = 10,
			opts = { nowait = true, silent = true },
			callback = function()
				state.description_expanded = not state.description_expanded
				refresh()
			end,
		})
	)
	help.register("Overview", items, { index = 3, buffer = buf })
	registrations[buf] = items
end

---@param buf integer
function M.teardown(buf)
	local registered = registrations[buf]
	if registered then
		help.remove("Overview", registered, { buffer = buf })
		registrations[buf] = nil
	end
end

return M
