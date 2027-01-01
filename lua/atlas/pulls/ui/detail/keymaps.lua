local M = {}

local help = require("atlas.ui.popups.help")
local detail_window = require("atlas.pulls.ui.detail.window")
local resolver = require("atlas.core.keymaps")
local utils = require("atlas.ui.shared.utils")
local state = require("atlas.pulls.ui.detail.state")
local actions = require("atlas.pulls.actions")
local action_runner = require("atlas.core.actions")
local links = require("atlas.ui.links")

local registrations = {}

local function open_links()
	local pr, provider = state.current_pr, state.provider
	if pr == nil or provider == nil then
		return
	end
	local loaded = state.links
	if loaded and (loaded.loading or loaded.error) then
		loaded = nil
	end
	links.select(provider, pr, "pr", loaded and loaded.items, require("atlas.pulls.ui.detail").way_back())
end

---@param lnum integer
---@return boolean
local function is_selectable(lnum)
	local entry = state.line_map[lnum]
	if entry == nil then
		return false
	end

	local tab_mod = state.tab_module(state.current_tab)
	if tab_mod and tab_mod.is_selectable_line then
		return tab_mod.is_selectable_line(lnum, entry)
	end

	return false
end

---@param pr PullRequest
---@param buf integer|nil
---@return AtlasPullActionContext|nil
local function action_context(pr, buf)
	local provider = state.provider
	if not provider then
		return nil
	end
	return {
		provider = provider,
		pr = pr,
		details = state.current_details,
		buf = buf,
	}
end

---@param action_id string
---@return boolean
local function supports_action(action_id)
	return state.provider ~= nil and action_runner.find(state.provider.capabilities.actions, action_id) ~= nil
end

---@param action_id AtlasKeymapActionId|AtlasKeymapActionId[]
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

local function open_current_line()
	local win, pr = state.win, state.current_pr
	if win == nil or not vim.api.nvim_win_is_valid(win) or pr == nil then
		return
	end

	local entry = state.line_map[vim.api.nvim_win_get_cursor(win)[1]]
	local tab_mod = state.tab_module(state.current_tab)
	if entry and tab_mod and tab_mod.open and tab_mod.open(pr, entry) then
		return
	end

	local back = require("atlas.pulls.ui.detail").way_back()
	links.open_at_cursor(win, { back = back, repository_url = pr.link.html })
end

---@return boolean
local function browse_current_line()
	local win = state.win
	if win == nil or not vim.api.nvim_win_is_valid(win) then
		return false
	end

	local pr = state.current_pr
	if links.browse_at_cursor(win, { repository_url = pr and pr.link.html }) then
		return true
	end

	local lnum = vim.api.nvim_win_get_cursor(win)[1]
	local entry = state.line_map[lnum]
	if not entry or not pr then
		return false
	end

	local tab_mod = state.tab_module(state.current_tab)
	if tab_mod and tab_mod.open_in_browser then
		return tab_mod.open_in_browser(pr, entry) == true
	end
	return false
end

---@param buf integer
function M.register(buf)
	local items = {}
	local function run_pr_action(action_id)
		return function()
			local pr = state.current_pr
			if pr == nil then
				return
			end
			local current = action_context(pr)
			if current then
				local on_update = state.on_update
				actions.run(action_id, current, function(result)
					require("atlas.pulls.ui.detail").apply_action_result(pr, on_update, result)
				end)
			end
		end
	end

	utils.insert_if(
		items,
		item("ui.next_item", {
			opts = { nowait = true, silent = true },
			hidden = true,
			callback = function()
				detail_window.move_cursor("down", is_selectable)
			end,
		})
	)
	utils.insert_if(
		items,
		item("ui.previous_item", {
			opts = { nowait = true, silent = true },
			hidden = true,
			callback = function()
				detail_window.move_cursor("up", is_selectable)
			end,
		})
	)
	utils.insert_if(
		items,
		item("ui.select", {
			index = 4,
			opts = { nowait = true, silent = true },
			callback = open_current_line,
		})
	)
	utils.insert_if(
		items,
		item("ui.open_in_browser", {
			index = 4,
			opts = { nowait = true, silent = true },
			callback = function()
				if browse_current_line() then
					return
				end
				local pr = state.current_pr
				if pr == nil then
					return
				end
				local context = action_context(pr, buf)
				if context then
					actions.run("open_in_browser", context)
				end
			end,
		})
	)
	utils.insert_if(
		items,
		item("ui.show_details", {
			index = 5,
			opts = { nowait = true, silent = true },
			callback = function()
				local win = state.win
				local provider, pr = state.provider, state.current_pr
				if win == nil or not vim.api.nvim_win_is_valid(win) or not provider or not pr then
					return
				end

				local link_context = { provider = provider.id, ref = pr.repo_full_name, repository_url = pr.link.html }
				if links.preview_at_cursor(win, link_context) then
					return
				end

				local tab_mod = state.tab_module(state.current_tab)
				if tab_mod and tab_mod.show_details then
					tab_mod.show_details(pr, state.line_map[vim.api.nvim_win_get_cursor(win)[1]])
				end
			end,
		})
	)
	utils.insert_if(
		items,
		item("ui.copy_url", {
			index = 9,
			opts = { nowait = true, silent = true },
			callback = run_pr_action("copy_url"),
		})
	)

	utils.insert_if(
		items,
		item({ "ui.refresh", "ui.refresh_view" }, {
			index = 80,
			opts = { nowait = true, silent = true },
			callback = function()
				require("atlas.pulls.ui.detail").refresh()
			end,
		})
	)

	if state.provider and state.provider.capabilities.actions then
		utils.insert_if(
			items,
			item("ui.open_actions", {
				index = 1,
				callback = function()
					local pr = state.current_pr
					if pr == nil then
						return
					end
					local context = action_context(pr, buf)
					if context then
						local on_update = state.on_update
						actions.open(context, function(result)
							require("atlas.pulls.ui.detail").apply_action_result(pr, on_update, result)
						end, {
							{
								label = "Open related items",
								icon = require("atlas.ui.shared.icons").get("link"),
								callback = open_links,
							},
						})
					end
				end,
			})
		)
	end

	utils.insert_if(
		items,
		item("pulls.open_diff", {
			index = 2,
			opts = { nowait = true },
			callback = function()
				local pr = state.current_pr
				if pr == nil then
					return
				end
				local context = action_context(pr, buf)
				if context then
					actions.run("open_diff", context)
				end
			end,
		})
	)

	utils.insert_if(
		items,
		item("pulls.checkout", {
			index = 6,
			opts = { nowait = true },
			callback = function()
				local pr = state.current_pr
				if pr == nil then
					return
				end
				local context = action_context(pr, buf)
				if context then
					actions.run("checkout", context)
				end
			end,
		})
	)

	local provider_detail = state.provider and state.provider.capabilities.ui and state.provider.capabilities.ui.detail
	if provider_detail and provider_detail.keymaps then
		for _, keymap in ipairs(provider_detail.keymaps()) do
			table.insert(items, {
				key = keymap.key,
				desc = keymap.desc,
				index = 7,
				opts = { nowait = true, silent = true },
				callback = keymap.callback,
			})
		end
	end

	if supports_action("edit_pr") then
		utils.insert_if(
			items,
			item("pulls.edit_pr", {
				index = 5,
				opts = { nowait = true, silent = true },
				callback = run_pr_action("edit_pr"),
			})
		)
	end

	if supports_action("toggle_subscription") then
		utils.insert_if(
			items,
			item("ui.toggle_subscription", {
				index = 30,
				opts = { nowait = true, silent = true },
				callback = run_pr_action("toggle_subscription"),
			})
		)
	end

	M.remove(buf)
	local general = items
	local navigation = {}
	utils.insert_if(
		general,
		item("ui.open_references", {
			index = 3,
			opts = { nowait = true, silent = true },
			callback = open_links,
		})
	)

	utils.insert_if(
		navigation,
		item("ui.next_panel_tab", {
			index = 11,
			opts = { nowait = true },
			callback = function()
				if require("atlas.pulls.ui.detail").is_open() then
					require("atlas.pulls.ui.detail").next_tab()
				end
			end,
		})
	)

	utils.insert_if(
		navigation,
		item("ui.previous_panel_tab", {
			index = 10,
			opts = { nowait = true },
			callback = function()
				if require("atlas.pulls.ui.detail").is_open() then
					require("atlas.pulls.ui.detail").prev_tab()
				end
			end,
		})
	)

	utils.insert_if(
		navigation,
		item("ui.help", {
			index = 100,
			opts = { nowait = true, silent = true },
			callback = function()
				help.toggle({ buffer = buf })
			end,
		})
	)

	utils.insert_if(
		navigation,
		item("ui.toggle_panel", {
			index = 12,
			callback = function()
				require("atlas.pulls.ui.detail").close()
			end,
		})
	)

	utils.insert_if(
		navigation,
		item("ui.close", {
			index = 101,
			opts = { nowait = true, silent = true },
			callback = function()
				if help.is_open() then
					return
				end
				if state.back then
					state.back()
				else
					require("atlas.pulls.ui.detail").close()
				end
			end,
		})
	)

	local custom_items = resolver.custom_items("pulls", function(callback)
		local pr = state.current_pr
		if not pr then
			return
		end
		local context = action_context(pr, buf)
		local on_update = state.on_update
		if context then
			return callback(context, function(result)
				require("atlas.pulls.ui.detail").apply_action_result(pr, on_update, result)
			end)
		end
	end)
	registrations[buf] = {
		{ group = "General", items = general, index = 1 },
		{ group = "Navigation", items = navigation, index = 2 },
		{ group = "Custom", items = custom_items, index = 4 },
	}
	for _, registration in ipairs(registrations[buf]) do
		help.register(registration.group, registration.items, { index = registration.index, buffer = buf })
	end
end

---@param buf integer
function M.remove(buf)
	local registered = registrations[buf]
	if registered then
		for _, registration in ipairs(registered) do
			help.remove(registration.group, registration.items, { buffer = buf })
		end
		registrations[buf] = nil
	end
end

---@return AtlasKeymapActionId[]
function M.hints()
	local tab_mod = state.tab_module(state.current_tab)
	if tab_mod and tab_mod.hints then
		return tab_mod.hints()
	end
	return {
		"pulls.open_diff",
		"pulls.checkout",
		"ui.open_actions",
	}
end

return M
