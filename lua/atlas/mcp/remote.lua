-- Socket handling adapted from org.nvim's lua/org/remote.lua
-- https://github.com/xheisenbugx/org.nvim (MIT, Copyright (c) 2026 Osvaldo Cordova Aburto)

-- The first Neovim that sets Atlas up listens on one socket per user.
-- atlas-mcp sends its messages there, so tools run with that Neovim's Atlas setup.
local M = {}

local is_win = vim.fn.has("win32") == 1

---@return string
function M.address()
	if is_win then
		return [[\\.\pipe\atlas.nvim.]] .. (vim.env.USERNAME or "user")
	end
	local run = vim.fn.stdpath("run")
	-- Without $XDG_RUNTIME_DIR this dir belongs to this Neovim only. Its parent is shared by all of them.
	if vim.startswith(vim.fn.tempname(), run .. "/") then
		run = vim.fs.dirname(run)
	end
	return vim.fs.joinpath(run, "atlas.nvim.sock")
end

---@param address string
---@return integer|nil
local function connect(address)
	local ok, channel = pcall(vim.fn.sockconnect, "pipe", address, { rpc = true })
	return ok and channel > 0 and channel or nil
end

---@param address string
---@return boolean
local function listening(address)
	local channel = connect(address)
	if channel then
		vim.fn.chanclose(channel)
	end
	return channel ~= nil
end

-- Listens unless another Neovim already does. A socket left by a crashed Neovim is removed first.
---@return string|nil address, string|nil err
function M.start()
	local address = M.address()
	if vim.tbl_contains(vim.fn.serverlist(), address) or listening(address) then
		return address
	end
	if not is_win then
		local stat = vim.uv.fs_stat(address)
		if stat and stat.type ~= "socket" then
			return nil, address .. " exists and is not a socket"
		end
		if stat then
			os.remove(address)
		end
		vim.fn.mkdir(vim.fs.dirname(address), "p", tonumber("700", 8))
	end
	local ok, err = pcall(vim.fn.serverstart, address)
	if not ok then
		return nil, "Cannot listen on " .. address .. ": " .. tostring(err)
	end
	return address
end

function M.setup()
	local _, err = M.start()
	if err then
		require("atlas.core.logger").logwarn("Atlas MCP socket not started", { error = err })
	end
	-- The Neovim that listened may have quit since.
	vim.api.nvim_create_autocmd("FocusGained", {
		group = vim.api.nvim_create_augroup("AtlasMcp", { clear = true }),
		callback = function()
			M.start()
		end,
	})
end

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
	editor = connect(M.address())
	if not editor then
		return false
	end
	local ok, info = pcall(vim.rpcrequest, editor, "nvim_get_api_info")
	editor_channel = ok and info[1] or nil
	return editor_channel ~= nil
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
