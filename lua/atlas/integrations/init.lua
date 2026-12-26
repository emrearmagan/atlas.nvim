---@brief Entry point for optional atlas integrations with external tools.
---@module 'atlas.integrations'
local config = require("atlas.config")

local M = {}

-- Called once from atlas.setup(), after the user config is merged.
function M.setup()
	local integrations = config.options.integrations
	local kimchi = type(integrations) == "table" and integrations.kimchi or nil
	if type(kimchi) == "table" and kimchi.enabled == true then
		require("atlas.integrations.kimchi").setup(kimchi)
	end
end

return M
