local notify = require("atlas.core.notify")

local M = {}

function M.run()
	local buf = vim.api.nvim_get_current_buf()
	if require("atlas.buffer.notes").hover(buf) then
		return
	end
	if require("atlas.buffer.references").hover(buf) then
		return
	end

	notify.info("Nothing to show under the cursor", { vim_notify = true })
end

return M
