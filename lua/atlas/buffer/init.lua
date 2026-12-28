local config = require("atlas.config")

local M = {}

function M.setup()
	if config.options.buffer.notes then
		require("atlas.buffer.notes").setup()
	end
	if #config.options.buffer.completion > 0 then
		require("atlas.buffer.completion").setup()
	end
end

return M
