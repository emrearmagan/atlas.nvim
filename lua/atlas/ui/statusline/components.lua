local config = require("atlas.config")
local icons = require("atlas.ui.shared.icons")
local keymaps = require("atlas.core.keymaps")

local M = {}

---@param ctx AtlasStatuslineContext
---@return string|nil
function M.user(ctx)
	local user = ctx.user
	local name = user and (user.username ~= "" and user.username or user.name)
	if name and name ~= "" then
		return string.format("%s @%s", icons.get("user"), name)
	end
end

---@return string
function M.version()
	return string.format("atlas (%s)", require("atlas.version"))
end

---@param buf integer
---@param action_ids AtlasKeymapActionId[]
---@param force? boolean
---@return AtlasStatuslineSegment[]|nil
function M.hints(buf, action_ids, force)
	if not force and not config.options.ui.statusline.show_hints then
		return nil
	end

	-- Only show keys actually mapped to the buffer
	local mapped = {}
	for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
		mapped[map.lhsraw] = true
	end

	local segments = {}
	for _, action_id in ipairs(action_ids) do
		local keymap = keymaps.resolve(action_id)
		if keymap and mapped[vim.keycode(keymap.key[1])] then
			if #segments > 0 then
				segments[#segments + 1] = { text = "|" }
			end
			segments[#segments + 1] = { text = keymap.key[1], hl_group = "AtlasFooterBackground" }
			segments[#segments + 1] = { text = keymap.label }
		end
	end
	return segments
end

---@return AtlasStatuslineSegment[]|nil
function M.help()
	local keymap = keymaps.resolve("ui.help")
	if keymap then
		return {
			{ text = keymap.key[1], hl_group = "AtlasFooterBackground" },
			{ text = keymap.label },
		}
	end
end

return M
