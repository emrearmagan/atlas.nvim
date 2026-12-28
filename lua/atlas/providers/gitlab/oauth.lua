local M = {}

local config = require("atlas.config")
local core = require("atlas.core.oauth")

local DEFAULT_SCOPES = { "api" }

local LOGIN_ERRORS = {
	access_denied = "GitLab denied the sign-in. If you did not deny it yourself, make sure the OAuth application is not Confidential.",
}

---@return AtlasGitLabConfig
local function options()
	return config.provider_options("gitlab") or {}
end

---@return AtlasOAuthSource|nil, string|nil
function M.source()
	local opts = options()
	if opts.auth_method ~= "oauth" then
		return nil, 'providers.gitlab.auth_method is not "oauth"'
	end

	local oauth = opts.oauth or {}
	if type(oauth.client_id) ~= "string" or oauth.client_id == "" then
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
		client_id = oauth.client_id,
		scopes = oauth.scopes or DEFAULT_SCOPES,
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
		if token == nil and login_err ~= nil then
			login_err = LOGIN_ERRORS[login_err:match("^[^:]+")] or login_err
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
