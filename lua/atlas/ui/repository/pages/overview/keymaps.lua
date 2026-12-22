local resolver = require("atlas.core.keymaps")
local help = require("atlas.ui.popups.help")
local links = require("atlas.ui.links")

local M = {}

---@param state RepositoryOverview
---@param callbacks table<string, function>
function M.setup(state, callbacks)
	---@param buf integer
	---@return AtlasHelpKeyItem[]
	local function register(buf)
		local items = {}
		local refresh = resolver.resolve({ "ui.refresh", "ui.refresh_view" })
		if refresh then
			table.insert(items, {
				key = refresh.key,
				desc = refresh.desc,
				index = 80,
				callback = function()
					callbacks.load(state)
				end,
				opts = { nowait = true, silent = true },
			})
		end
		local select = resolver.resolve("ui.select")
		if select and buf == state.buf then
			table.insert(items, {
				key = select.key,
				desc = select.desc,
				index = 4,
				callback = function()
					links.open_at_cursor(state.win, { repository_url = state.repo.html_url })
				end,
				opts = { nowait = true, silent = true },
			})
		end
		local open_in_browser = resolver.resolve("ui.open_in_browser")
		if open_in_browser then
			table.insert(items, {
				key = open_in_browser.key,
				desc = open_in_browser.desc,
				index = 4,
				callback = function()
					callbacks.open_in_browser(state)
				end,
				opts = { nowait = true, silent = true },
			})
		end
		local copy_url = resolver.resolve("ui.copy_url")
		if copy_url then
			table.insert(items, {
				key = copy_url.key,
				desc = copy_url.desc,
				index = 9,
				callback = function()
					callbacks.copy_url(state)
				end,
				opts = { nowait = true, silent = true },
			})
		end

		help.register("General", items, { buffer = buf, index = 1 })
		return items
	end

	register(state.buf)
	state.keymaps = register(state.sidebar_buf)
end

return M
