local server = require("atlas.lsp.server")

local Methods = vim.lsp.protocol.Methods

local M = {}

M.name = "atlas"

---@class AtlasLspBuffer
---@field completion AtlasCompletionBuffer|nil

---@type table<integer, AtlasLspBuffer>
local buffers = {}

local cmd = server.create({
	name = M.name,
	capabilities = function()
		return {
			positionEncoding = "utf-8",
			completionProvider = {
				triggerCharacters = require("atlas.completion").trigger_characters(),
				resolveProvider = false,
			},
		}
	end,
	handlers = {
		[Methods.textDocument_completion] = function(params, done)
			return require("atlas.completion").handle(params, done)
		end,
	},
})

---@param buf integer
---@param data AtlasLspBuffer
---@return integer|nil client_id
function M.attach(buf, data)
	buffers[buf] = data
	vim.api.nvim_create_autocmd("BufWipeout", {
		group = vim.api.nvim_create_augroup("AtlasLsp" .. buf, { clear = true }),
		buffer = buf,
		once = true,
		callback = function()
			buffers[buf] = nil
		end,
	})
	return vim.lsp.start({ name = M.name, cmd = cmd }, { bufnr = buf })
end

---@param uri string
---@return integer|nil buf, AtlasLspBuffer|nil data
function M.buffer(uri)
	for buf, data in pairs(buffers) do
		if vim.api.nvim_buf_is_valid(buf) and vim.uri_from_bufnr(buf) == uri then
			return buf, data
		end
	end
	-- Unnamed buffers all share the `file://` URI.
	local current = vim.api.nvim_get_current_buf()
	if buffers[current] then
		return current, buffers[current]
	end
end

return M
