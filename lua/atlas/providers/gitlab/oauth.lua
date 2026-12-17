local M = {}

local config = require("atlas.config")
local core = require("atlas.core.oauth")

local DEFAULT_SCOPES = { "api" }

---@return AtlasGitLabConfig
local function options()
	return config.provider_options("gitlab") or {}
end

---@return boolean
function M.enabled()
	return options().auth_method == "oauth"
end

---@return string[]|nil
local function scopes()
	local configured = (options().oauth or {}).scopes
	if type(configured) == "string" then
		return vim.split(configured, "%s+", { trimempty = true })
	end
	if type(configured) == "table" and #configured > 0 then
		return configured
	end
	return DEFAULT_SCOPES
end

---@return AtlasOAuthSource|nil, string|nil
function M.source()
	local opts = options()
	if opts.auth_method ~= "oauth" then
		return nil, 'providers.gitlab.auth_method is not "oauth"'
	end

	local client_id = (opts.oauth or {}).client_id
	if type(client_id) ~= "string" or client_id == "" then
		return nil, "Missing providers.gitlab.oauth.client_id"
	end

	local base = require("atlas.providers.gitlab.client").base_url()
	if base == "" then
		return nil, "Missing providers.gitlab.base_url"
	end
	local host = base:match("^%a+://([^/]+)") or base

	return {
		id = "gitlab",
		host = host,
		client_id = client_id,
		scopes = scopes(),
		device_url = base .. "/oauth/authorize_device",
		token_url = base .. "/oauth/token",
	}
end

---@param opts AtlasOAuthLoginOptions|nil
---@param callback fun(token: AtlasOAuthToken|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.login(opts, callback)
	local source, err = M.source()
	if source == nil then
		callback(nil, err)
		return nil
	end
	return core.login(source, opts, function(token, login_err)
		if token == nil and login_err ~= nil and login_err:find("^invalid_client") then
			login_err =
				"GitLab rejected the OAuth application. Check providers.gitlab.oauth.client_id and that the application is not Confidential."
		end
		callback(token, login_err)
	end)
end

---@param callback fun(token: string|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.ensure(callback)
	local source, err = M.source()
	if source == nil then
		callback(nil, err)
		return nil
	end
	return core.ensure(source, callback)
end

---@return AtlasOAuthToken|nil
function M.token()
	local source = M.source()
	if source == nil then
		return nil
	end
	return core.load(source)
end

---@return string|nil
function M.logout()
	local source, err = M.source()
	if source == nil then
		return err
	end
	return core.clear(source)
end

return M
