local M = {}

local notify = require("atlas.core.notify")
local providers = require("atlas.providers")

---@type { cancel: fun() }|nil
local active

---@param id AtlasProviderId
---@return AtlasOAuthCapability|nil
local function adapter(id)
	local provider = providers[id]
	local capabilities = provider and provider.capabilities
	return capabilities and capabilities.oauth or nil
end

---@return string[]
function M.providers()
	local ids = {}
	for _, provider in ipairs(providers.list()) do
		if provider.capabilities and provider.capabilities.oauth ~= nil then
			table.insert(ids, provider.id)
		end
	end
	return ids
end

---@param arglead string
---@param values string[]
---@return string[]
local function match(arglead, values)
	return vim.tbl_filter(function(value)
		return value:find(arglead, 1, true) == 1
	end, values)
end

---@param arglead string
---@param args string[]
---@return string[]
function M.complete(arglead, args)
	local ids = M.providers()
	if #args == 0 then
		return match(arglead, vim.list_extend({ "logout" }, ids))
	end

	if args[1]:lower() == "logout" then
		if #args == 1 and arglead == args[1] then
			return { "logout" }
		end
		return #args <= 2 and match(arglead, ids) or {}
	end

	if #args == 1 and arglead == args[1] then
		return match(arglead, ids)
	end
	return {}
end

---@param id string
---@return string
local function status(id)
	local a = adapter(id)
	local source, err = a.source()
	if source == nil then
		return id .. ": " .. (err or "OAuth is not configured")
	end

	local token = a.token()
	if require("atlas.core.oauth").valid(token) then
		return string.format("%s: signed in to %s", id, source.host)
	end
	if token ~= nil and token.refresh_token ~= nil then
		return string.format("%s: session expired, Atlas will refresh it on the next request", id)
	end
	return string.format("%s: not signed in. Run :Atlas auth %s", id, id)
end

---@param args string[]
---@return boolean
function M.run(args)
	local sub = args[1] and args[1]:lower() or nil

	if sub == "logout" then
		local id = args[2] and args[2]:lower() or nil
		if id == nil then
			return false
		end
		local a = adapter(id)
		if a == nil then
			notify.error("OAuth is not supported for " .. id, { vim_notify = true })
			return true
		end
		if active ~= nil then
			active.cancel()
			active = nil
		end
		local err = a.logout()
		if err ~= nil then
			notify.error(err, { vim_notify = true })
		else
			notify.success("Signed out of " .. id, { vim_notify = true })
		end
		return true
	end

	if sub == nil then
		local lines = {}
		for _, id in ipairs(M.providers()) do
			table.insert(lines, status(id))
		end
		if #lines == 0 then
			notify.info("No providers support OAuth")
		else
			notify.info(table.concat(lines, "\n"))
		end
		return true
	end

	local a = adapter(sub)
	if a == nil then
		notify.error("OAuth is not supported for " .. sub, { vim_notify = true })
		return true
	end

	local source, err = a.source()
	if source == nil then
		notify.error(err, { vim_notify = true })
		return true
	end

	if require("atlas.core.oauth").valid(a.token()) then
		notify.info(
			string.format("Already signed in to %s. Run :Atlas auth logout %s to sign in again.", source.id, source.id),
			{ vim_notify = true }
		)
		return true
	end

	if active ~= nil then
		active.cancel()
	end
	notify.info("Opening " .. source.host .. " in your browser")
	active = a.login({
		on_code = function(code, uri, complete)
			pcall(vim.fn.setreg, "+", code)
			notify.info(string.format("Enter code %s at %s", code, uri), { vim_notify = true })
			if uri ~= nil then
				vim.ui.open(complete or uri)
			end
		end,
	}, function(token, login_err)
		active = nil
		if token ~= nil then
			notify.success("Signed in to " .. source.id, { vim_notify = true })
		else
			notify.error(login_err or "OAuth sign-in failed", { vim_notify = true })
		end
	end)

	return true
end

return M
