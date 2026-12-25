local config = require("atlas.config")
local context = require("atlas.buffer.context")

local M = {}

---@param buf integer
local function attach(buf)
	local file = context.file(buf)
	if not file then
		return
	end

	context.repository(file.root, function(repository)
		if repository and config.provider_options(repository.provider) and vim.api.nvim_buf_is_valid(buf) then
			require("atlas.completion").attach(buf, {
				context = { provider = repository.provider, repository = repository.repo_full_name },
				sources = { "issues", "pulls", "users" },
			})
		end
	end)
end

function M.setup()
	vim.api.nvim_create_autocmd("FileType", {
		group = vim.api.nvim_create_augroup("AtlasBufferCompletion", { clear = true }),
		pattern = config.options.buffer.completion,
		callback = function(event)
			attach(event.buf)
		end,
	})
end

return M
