local config = require("atlas.config")

local M = {}

function M.setup()
	if config.options.buffer.notes then
		require("atlas.buffer.notes").setup()
	end
end

return M
