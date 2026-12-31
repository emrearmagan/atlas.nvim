-- Socket handling adapted from org.nvim's lua/org/remote.lua
-- https://github.com/xheisenbugx/org.nvim (MIT, Copyright (c) 2026 Osvaldo Cordova Aburto)

-- The first Neovim that sets Atlas up listens on one socket per user.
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

---@return integer|nil
function M.connect()
	local ok, channel = pcall(vim.fn.sockconnect, "pipe", M.address(), { rpc = true })
	return ok and channel > 0 and channel or nil
end

---@return boolean
local function listening()
	local channel = M.connect()
	if channel then
		vim.fn.chanclose(channel)
	end
	return channel ~= nil
end

-- Listens unless another Neovim already does. A socket left by a crashed Neovim is removed first.
---@return string|nil address, string|nil err
function M.start()
	local address = M.address()
	if vim.tbl_contains(vim.fn.serverlist(), address) or listening() then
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
	if not require("atlas.config").options.socket.enabled then
		return
	end
	local _, err = M.start()
	if err then
		require("atlas.core.logger").logwarn("Atlas socket not started", { error = err })
	end
	-- The Neovim that listened may have quit since.
	vim.api.nvim_create_autocmd("FocusGained", {
		group = vim.api.nvim_create_augroup("AtlasSocket", { clear = true }),
		callback = function()
			M.start()
		end,
	})
end

---@param code string
---@param args any[]
function M.exec(code, args)
	local channel = M.connect()
	if not channel then
		return
	end
	local ok, mode = pcall(vim.rpcrequest, channel, "nvim_get_mode")
	if ok and not mode.blocking then
		pcall(vim.rpcrequest, channel, "nvim_exec_lua", code, args)
	end
	vim.fn.chanclose(channel)
end

return M
