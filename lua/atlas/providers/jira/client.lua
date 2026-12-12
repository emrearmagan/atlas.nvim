local M = {}

local cache = require("atlas.core.cache")
local config = require("atlas.config")
local instances = require("atlas.providers.instances")
local http = require("atlas.core.http")
local memory_cache = require("atlas.core.memory_cache")
local logger = require("atlas.core.logger")

---@return AtlasJiraConfig
local function provider_options()
	return config.provider_options("jira") or {}
end

---@return string|nil
local function auth_error()
	local jira = provider_options()
	local base_url = jira.base_url
	local email = jira.email or ""
	local token = jira.token

	if not base_url or base_url == "" or not token or token == "" then
		return "Missing Jira credentials in config (providers.jira.base_url, providers.jira.token)"
	end
	if jira.auth_method ~= "bearer" and email == "" then
		return "Missing Jira credentials in config (providers.jira.email)"
	end

	return nil
end

---@return table<string, string>
local function build_headers()
	local jira = provider_options()
	local email = jira.email or ""
	local token = jira.token or ""
	local auth_header = "Basic " .. vim.base64.encode(string.format("%s:%s", email, token))
	if jira.auth_method == "bearer" then
		auth_header = "Bearer " .. token
	end
	return {
		authorization = auth_header,
		["Content-Type"] = "application/json",
		Accept = "application/json",
	}
end

---@return string
function M.base_url()
	return tostring(provider_options().base_url or "")
end

---@return boolean
function M.is_server()
	return provider_options().api_type == "server"
end

---@return string
local function api_path()
	return "/rest/api/" .. (M.is_server() and "2" or "3")
end

---@return number
local function cache_ttl()
	return tonumber(provider_options().cache_ttl) or 300
end

---@param key string
---@return string
local function cache_key(key)
	return "jira:" .. (instances.active("jira") or "default") .. ":" .. key
end

---@param key string
---@return any|nil, boolean
function M.get_cache(key)
	if cache_ttl() <= 0 then
		return nil, false
	end

	local entry = memory_cache.get(cache_key(key))
	if not entry then
		return nil, false
	end

	return entry.value, true
end

---@param key string
---@param value any
---@param ttl? number
function M.set_cache(key, value, ttl)
	if cache_ttl() <= 0 then
		return
	end
	memory_cache.set(cache_key(key), value, ttl or cache_ttl())
end

---@param key string
---@return any|nil, boolean
function M.get_persistent_cache(key)
	if cache_ttl() <= 0 then
		return nil, false
	end
	local entry = cache.get(cache_key(key))
	if not entry or entry.value == nil then
		return nil, false
	end
	return entry.value, true
end

---@param key string
---@param value any
---@param ttl? number
function M.set_persistent_cache(key, value, ttl)
	if cache_ttl() <= 0 then
		return
	end
	cache.set(cache_key(key), value, ttl or cache_ttl())
end

function M.clear_cache()
	memory_cache.clear_prefix(cache_key(""))
	cache.clear_prefix(cache_key(""))
end

---@param method string
---@param endpoint string Relative to the Jira API, or a full /rest/ path.
---@param data table|nil
---@param on_done fun(result: table|nil, err: string|nil)
---@param ctx table|nil   optional extra context merged into the request log line (e.g. { action, issue_key, ... })
---@return { job_id: integer, cancel: fun() }|nil
function M.request(method, endpoint, data, on_done, ctx)
	local auth_err = auth_error()
	if auth_err then
		logger.logerror("Jira auth missing", { error = auth_err })
		on_done(nil, auth_err)
		return nil
	end

	local path = endpoint:match("^/rest/") and endpoint or api_path() .. endpoint
	local url = M.base_url() .. path
	local headers = build_headers()
	local payload = nil
	if data ~= nil then
		local ok, encoded = pcall(vim.fn.json_encode, data)
		if not ok then
			logger.logerror("Jira payload encode failed", {
				method = method,
				endpoint = endpoint,
				error = tostring(encoded),
			})
			on_done(nil, "Request payload is invalid")
			return nil
		end
		payload = encoded
	end

	local log = vim.tbl_extend("keep", { method = method, endpoint = endpoint }, ctx or {})
	local message = log.action or "Jira request"
	log.action = nil
	logger.loginfo(message, log)
	return http.curl_request(method, url, headers, payload, function(result, err)
		if result and (result.errorMessage or result.errorMessages or result.errors) then
			local messages = {}
			if result.errorMessage then
				table.insert(messages, result.errorMessage)
			end
			for _, msg in ipairs(result.errorMessages or {}) do
				table.insert(messages, msg)
			end
			for k, v in pairs(result.errors or {}) do
				table.insert(messages, k .. ": " .. v)
			end
			if #messages > 0 then
				logger.logerror(
					message .. " failed",
					vim.tbl_extend("force", {}, log, { error = table.concat(messages, "; ") })
				)
				on_done(nil, table.concat(messages, "; "))
				return
			end
		end

		if err then
			logger.logerror(message .. " failed", vim.tbl_extend("force", {}, log, { error = tostring(err) }))
			on_done(nil, err)
			return
		end

		if type(result) ~= "table" then
			logger.logerror(
				message .. " failed",
				vim.tbl_extend("force", {}, log, { error = "Jira response is not a JSON object" })
			)
			on_done(nil, "Jira response is not a JSON object")
			return
		end

		if method ~= "GET" and not endpoint:match("^/search") and endpoint ~= "/issue/bulkfetch" then
			M.clear_cache()
		end
		on_done(result, nil)
	end)
end

return M
