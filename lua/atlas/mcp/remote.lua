-- Relay adapted from org.nvim's lua/org/remote.lua
-- https://github.com/xheisenbugx/org.nvim (MIT, Copyright (c) 2026 Osvaldo Cordova Aburto)

-- atlas-mcp sends its messages to the Neovim that listens, so tools run with that Neovim's Atlas setup.
local socket = require("atlas.socket")

local M = {}

-- Runs in the Neovim that listens, called by atlas-mcp.
---@param channel integer
---@param line string
---@param cwd string
function M.receive(channel, line, cwd)
	vim.schedule(function()
		require("atlas.mcp").handle(line, function(response)
			pcall(vim.rpcnotify, channel, "nvim_exec_lua", "require('atlas.mcp.remote').reply(...)", { response })
		end, { cwd = cwd })
	end)
end

---@type integer|nil
local editor
---@type integer|nil
local editor_channel -- This process's channel id in the editor.
---@type fun(response: string)|nil
local respond

---@return boolean
local function connected()
	if editor and next(vim.api.nvim_get_chan_info(editor)) then
		return true
	end
	editor = socket.connect()
	if not editor then
		return false
	end
	local ok, info = pcall(vim.rpcrequest, editor, "nvim_get_api_info")
	if not ok then
		editor = nil
		return false
	end
	editor_channel = info[1]
	return true
end

-- Sends an MCP message to the Neovim that listens. Its responses go to write.
---@param line string
---@param write fun(response: string)
---@return boolean sent, string|nil err Why it was not sent.
function M.forward(line, write)
	respond = write
	if not connected() then
		return false, "Atlas needs Neovim running with Atlas set up"
	end
	local ok, mode = pcall(vim.rpcrequest, editor, "nvim_get_mode")
	if ok and mode.blocking then
		return false, "Neovim is waiting for input. Try again once that's done"
	end
	local code = "require('atlas.mcp.remote').receive(...)"
	ok = ok and pcall(vim.rpcrequest, editor, "nvim_exec_lua", code, { editor_channel, line, vim.fn.getcwd() })
	if not ok then
		editor = nil
		return false, "Lost the connection to Neovim"
	end
	return true
end

-- Runs in atlas-mcp, called by the Neovim it forwarded to.
---@param response string
function M.reply(response)
	if respond then
		respond(response)
	end
end

return M
