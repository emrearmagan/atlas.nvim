local M = {}

local http = require("atlas.core.http")
local logger = require("atlas.core.logger")
local storage = require("atlas.core.storage")
local utils = require("atlas.core.utils")

local DEVICE_GRANT = "urn:ietf:params:oauth:grant-type:device_code"
local EXPIRY_SKEW = 60

-- OAuth 2.0 device authorization grant (RFC 8628) shared by providers.
-- Tokens live under the Atlas data directory with owner-only permissions.

---@class AtlasOAuthSource
---@field id AtlasProviderId Provider id, also used in the auth command.
---@field host string Host the token belongs to.
---@field client_id string OAuth application client id.
---@field scopes string[] Requested scopes.
---@field device_url string Device authorization endpoint.
---@field token_url string Token endpoint.

---@class AtlasOAuthToken
---@field access_token string
---@field refresh_token string|nil
---@field expires_at integer|nil
---@field token_type string|nil
---@field scope string|nil
---@field client_id string|nil

local HEADERS = {
	Accept = "application/json",
	["Content-Type"] = "application/x-www-form-urlencoded",
	["User-Agent"] = "atlas.nvim",
}

---@type table<string, { waiters: table[], request?: { cancel: fun() }|nil }>
local refreshing = {}

---@param params table<string, string>
---@return string
local function form(params)
	local parts = {}
	for key, value in pairs(params) do
		table.insert(parts, utils.url_encode(key) .. "=" .. utils.url_encode(tostring(value)))
	end
	table.sort(parts)
	return table.concat(parts, "&")
end

---@param result any
---@param err string|nil
---@param status integer|nil
---@return string
local function error_text(result, err, status)
	if type(result) == "table" then
		local code = result.error
		local description = result.error_description
		if code ~= nil and description ~= nil and description ~= code then
			return tostring(code) .. ": " .. tostring(description)
		end
		if code ~= nil then
			return tostring(code)
		end
	end
	if err ~= nil and err ~= "" then
		return tostring(err)
	end
	if status ~= nil then
		return "OAuth request failed (HTTP " .. tostring(status) .. ")"
	end
	return "OAuth request failed"
end

---OAuth tokens live beside the pruned Atlas data directory, not inside it.
---@return string
local function token_dir()
	return vim.fs.joinpath(vim.fs.dirname(storage.root()), "atlas-oauth")
end

---@param value string
---@return string
local function safe(value)
	return (tostring(value):lower():gsub("[^%w%._-]", "_"))
end

---@param source AtlasOAuthSource
---@return string
function M.path(source)
	return vim.fs.joinpath(token_dir(), source.id .. "-" .. safe(source.host) .. ".json")
end

---@param source AtlasOAuthSource
---@return AtlasOAuthToken|nil
function M.load(source)
	local token, err = storage.read(M.path(source))
	if err ~= nil then
		logger.logwarn("OAuth token read failed", { provider = source.id, error = err })
		return nil
	end
	if type(token) ~= "table" or type(token.access_token) ~= "string" or token.access_token == "" then
		return nil
	end
	if token.client_id ~= nil and token.client_id ~= source.client_id then
		return nil
	end
	return token
end

---@param token AtlasOAuthToken|nil
---@return boolean
function M.valid(token)
	if token == nil or type(token.access_token) ~= "string" or token.access_token == "" then
		return false
	end
	if token.expires_at == nil then
		return true
	end
	return tonumber(token.expires_at) > os.time() + EXPIRY_SKEW
end

---@param source AtlasOAuthSource
---@param result table
---@return AtlasOAuthToken|nil, string|nil
function M.save(source, result)
	if type(result) ~= "table" or type(result.access_token) ~= "string" or result.access_token == "" then
		return nil, "OAuth response did not include an access token"
	end

	local previous = M.load(source) or {}
	---@type AtlasOAuthToken
	local token = {
		access_token = result.access_token,
		refresh_token = result.refresh_token or previous.refresh_token,
		token_type = result.token_type or previous.token_type,
		scope = result.scope or previous.scope,
		client_id = source.client_id,
	}

	local expires_in = tonumber(result.expires_in)
	if expires_in ~= nil and expires_in > 0 then
		token.expires_at = os.time() + expires_in
	end

	pcall(vim.fn.mkdir, token_dir(), "p", 448)
	local err = storage.write(M.path(source), token)
	if err ~= nil then
		logger.logerror("OAuth token save failed", { provider = source.id, error = err })
		return nil, err
	end
	pcall(vim.uv.fs_chmod, M.path(source), 384)

	return token
end

---@param source AtlasOAuthSource
---@return string|nil
function M.clear(source)
	local path = M.path(source)
	if vim.fn.filereadable(path) ~= 1 then
		return nil
	end
	if vim.fn.delete(path) ~= 0 then
		return "Unable to delete " .. path
	end
	return nil
end

---@param source AtlasOAuthSource
---@return string
function M.not_signed_in(source)
	return string.format("Not signed in to %s. Run :Atlas auth %s", source.id, source.id)
end

---@param key string
---@param state { waiters: table[], request?: { cancel: fun() }|nil }
---@param waiter table
---@return { cancel: fun() }
local function waiter_handle(key, state, waiter)
	return {
		cancel = function()
			waiter.cancelled = true
			if refreshing[key] ~= state then
				return
			end
			for _, item in ipairs(state.waiters) do
				if not item.cancelled then
					return
				end
			end
			refreshing[key] = nil
			if state.request ~= nil then
				pcall(state.request.cancel)
			end
		end,
	}
end

---@param source AtlasOAuthSource
---@param token AtlasOAuthToken
---@param callback fun(token: string|nil, err: string|nil)
---@return { cancel: fun() }
local function refresh(source, token, callback)
	local key = table.concat({ source.id, source.host, source.client_id }, "|")
	local state = refreshing[key]
	if state ~= nil then
		local waiter = { callback = callback, cancelled = false }
		table.insert(state.waiters, waiter)
		return waiter_handle(key, state, waiter)
	end

	local waiter = { callback = callback, cancelled = false }
	state = { waiters = { waiter } }
	refreshing[key] = state

	local function finish(new_token, err)
		if refreshing[key] ~= state then
			return
		end
		refreshing[key] = nil
		state.request = nil
		for _, item in ipairs(state.waiters) do
			if not item.cancelled then
				if new_token ~= nil then
					item.callback(new_token.access_token, nil)
				else
					item.callback(nil, err)
				end
			end
		end
	end

	logger.loginfo("OAuth token refresh", { provider = source.id, host = source.host })
	state.request = http.curl_request(
		"POST",
		source.token_url,
		HEADERS,
		form({
			grant_type = "refresh_token",
			client_id = source.client_id,
			refresh_token = token.refresh_token,
		}),
		function(result, err, status)
			if type(result) == "table" and result.access_token ~= nil then
				local saved, save_err = M.save(source, result)
				if saved == nil then
					finish(nil, save_err)
					return
				end
				finish(saved, nil)
				return
			end

			local message = error_text(result, err, status)
			local code = type(result) == "table" and tostring(result.error or "") or ""
			if code == "bad_refresh_token" or code == "invalid_grant" then
				M.clear(source)
				message = "OAuth session expired. Run :Atlas auth " .. source.id
			end
			finish(nil, message)
		end
	)

	return waiter_handle(key, state, waiter)
end

---@param source AtlasOAuthSource
---@param callback fun(token: string|nil, err: string|nil)
---@return { cancel: fun() }
function M.ensure(source, callback)
	local token = M.load(source)
	if M.valid(token) then
		callback(token.access_token, nil)
		return { cancel = function() end }
	end
	if token ~= nil and token.refresh_token ~= nil then
		return refresh(source, token, callback)
	end

	if token ~= nil then
		callback(nil, "OAuth session expired. Run :Atlas auth " .. source.id)
	else
		callback(nil, M.not_signed_in(source))
	end
	return { cancel = function() end }
end

---@class AtlasOAuthLoginOptions
---@field on_code fun(user_code: string, verification_uri: string, verification_uri_complete: string|nil)|nil

---@param source AtlasOAuthSource
---@param opts AtlasOAuthLoginOptions|nil
---@param callback fun(token: AtlasOAuthToken|nil, err: string|nil)
---@return { cancel: fun() }
function M.login(source, opts, callback)
	opts = opts or {}

	local handle = {
		cancelled = false,
		request = nil,
		timer = nil,
		interval = 5,
	}

	local function stop_timer()
		if handle.timer ~= nil then
			pcall(function()
				handle.timer:stop()
			end)
			pcall(function()
				handle.timer:close()
			end)
			handle.timer = nil
		end
	end

	local function finish(token, err)
		if handle.cancelled then
			return
		end
		handle.cancelled = true
		stop_timer()
		if handle.request ~= nil then
			pcall(handle.request.cancel)
			handle.request = nil
		end
		callback(token, err)
	end

	handle.cancel = function()
		handle.cancelled = true
		stop_timer()
		if handle.request ~= nil then
			pcall(handle.request.cancel)
			handle.request = nil
		end
	end

	logger.loginfo("OAuth device flow started", { provider = source.id, host = source.host })
	handle.request = http.curl_request(
		"POST",
		source.device_url,
		HEADERS,
		form({
			client_id = source.client_id,
			scope = table.concat(source.scopes, " "),
		}),
		function(device, err, status)
			handle.request = nil
			if handle.cancelled then
				return
			end
			if type(device) ~= "table" or device.device_code == nil then
				finish(nil, error_text(device, err, status))
				return
			end

			handle.interval = math.max(tonumber(device.interval) or 5, 1)
			local deadline = os.time() + (tonumber(device.expires_in) or 900)
			if opts.on_code ~= nil then
				pcall(opts.on_code, device.user_code, device.verification_uri, device.verification_uri_complete)
			end

			local function poll()
				if handle.cancelled then
					return
				end
				if os.time() > deadline then
					finish(nil, "OAuth device code expired")
					return
				end

				handle.request = http.curl_request(
					"POST",
					source.token_url,
					HEADERS,
					form({
						client_id = source.client_id,
						device_code = device.device_code,
						grant_type = DEVICE_GRANT,
					}),
					function(result, token_err, token_status)
						handle.request = nil
						if handle.cancelled then
							return
						end

						if type(result) == "table" and result.access_token ~= nil then
							local saved, save_err = M.save(source, result)
							if saved == nil then
								finish(nil, save_err)
							else
								finish(saved, nil)
							end
							return
						end

						local code = type(result) == "table" and tostring(result.error or "") or ""
						if code == "authorization_pending" then
							handle.timer = vim.defer_fn(poll, handle.interval * 1000)
							return
						end
						if code == "slow_down" then
							handle.interval = handle.interval + 5
							handle.timer = vim.defer_fn(poll, handle.interval * 1000)
							return
						end

						finish(nil, error_text(result, token_err, token_status))
					end
				)
			end

			handle.timer = vim.defer_fn(poll, handle.interval * 1000)
		end
	)

	return handle
end

return M
