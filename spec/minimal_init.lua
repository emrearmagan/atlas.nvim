-- Keep your Neovim setup out: drop your dirs from 'runtimepath' like `nvim --clean`, and send stdpath() to .tests.
for _, dir in ipairs({ vim.fn.stdpath("config"), vim.fn.stdpath("data") .. "/site" }) do
	vim.opt.runtimepath:remove(dir)
	vim.opt.runtimepath:remove(dir .. "/after")
end
local root = vim.fn.getcwd() .. "/.tests"
for _, name in ipairs({ "config", "data", "state", "cache" }) do
	vim.env[("XDG_%s_HOME"):format(name:upper())] = root .. "/" .. name
end

-- Revert every stub after each test, like luassert's snapshot example but for all specs.
local busted = require("busted")
local luassert = require("luassert")
local snapshot
busted.before_each(function()
	snapshot = luassert:snapshot()
end)
busted.after_each(function()
	snapshot:revert()
end)
