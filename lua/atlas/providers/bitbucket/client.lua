local M = {}

local cache = require("atlas.core.cache")
local config = require("atlas.config")
local logger = require("atlas.core.logger")
local http = require("atlas.core.http")
local memory_cache = require("atlas.core.memory_cache")
local swr = require("atlas.core.swr")

local API_BASE = "https://api.bitbucket.org/2.0"

---@param err any
---@return string
local function sanitize_error(err)
	return (tostring(err or ""):gsub("[\r\n]+", " | "))
end

---@return string, string, string|nil
function M.get_auth()
	local bb = config.provider_options("bitbucket") or {}
	local user = tostring(bb.user or "")
	local token = tostring(bb.token or "")

	if user == "" or token == "" then
		return "", "", "Missing Bitbucket credentials in config (providers.bitbucket.user / providers.bitbucket.token)"
	end

	return user, token, nil
end

---@param has_body boolean
---@return table<string, string>|nil, string|nil
local function build_headers(has_body)
	local user, token, auth_err = M.get_auth()
	if auth_err then
		local err = sanitize_error(auth_err)
		logger.logerror("Bitbucket auth missing", { error = err })
		return nil, err
	end

	local auth = vim.base64.encode(string.format("%s:%s", user, token))
	return {
		Authorization = "Basic " .. auth,
		["Content-Type"] = has_body and "application/json" or nil,
		Accept = "application/json",
	}
end

---@param url string
---@return string
local function request_url(url)
	if url:match("^https?://") then
		return url
	end
	if url:sub(1, 1) ~= "/" then
		url = "/" .. url
	end
	return API_BASE .. url
end

---@param method string
---@param url string
---@param ctx table|nil
---@return string, table
local function log_request(method, url, ctx)
	local log = vim.tbl_extend("keep", { method = method, endpoint = url }, ctx or {})
	local message = log.action or "Bitbucket request"
	log.action = nil
	logger.loginfo(message, log)
	return message, log
end

---@return number
local function cache_ttl()
	local bb = config.provider_options("bitbucket")
	return tonumber(bb and bb.cache_ttl) or 300
end

---@param key string
---@return string
local function cache_key(key)
	return "bitbucket:" .. key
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
---@param ttl number|nil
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
---@param ttl number|nil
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

---Fetches through the stale-while-revalidate helper.
---`on_done` may fire twice: once with a cached copy, then again with fresh data.
---With `silent_updates` it fires at most once and the refresh only updates the store.
---@param key string Cache key without the provider prefix.
---@param ttl number|nil Seconds the copy stays fresh. Zero or less disables caching. Defaults to the provider cache_ttl.
---@param run_request fun(done: fun(value: any|nil, err: string|nil)): { cancel: fun() }|nil Starts one request.
---@param on_done fun(value: any|nil, err: string|nil)
---@param opts { force_refresh?: boolean, silent_updates?: boolean }|nil
---@return { cancel: fun() }
function M.request_cached(key, ttl, run_request, on_done, opts)
	opts = opts or {}
	ttl = ttl or cache_ttl()
	local callbacks = swr.callbacks(on_done)
	return swr.fetch(cache_key(key), {
		ttl = ttl,
		fetch = run_request,
		on_data = callbacks.on_data,
		on_error = callbacks.on_error,
		force_refresh = opts.force_refresh,
		silent_updates = opts.silent_updates,
	})
end

---@param result table
---@return string|nil
local function api_error_message(result)
	if result.error == nil then
		return nil
	end
	if type(result.error) == "table" and result.error.message then
		return tostring(result.error.message)
	end
	if type(result.error) == "string" then
		return result.error
	end
	return "Bitbucket API error"
end

---@param url string
---@param _ref string|nil
---@param on_done fun(content?: string, err?: string)
---@return { cancel: fun() }
function M.download_image(url, _ref, on_done)
	if not url:find("^https://bitbucket%.org/") then
		return http.download(url, {}, on_done)
	end

	-- I couldn't find a way to load Bitbucket's own images with a token (see BCLOUD-22105).
	on_done(nil, "Bitbucket doesn't support image previews")
	return { cancel = function() end }
end

---@param method string "GET"|"POST"|"PUT"|"DELETE"
---@param url string Full URL or endpoint
---@param data table|nil JSON body
---@param callback fun(result: table|nil, err: string|nil)
---@param ctx table|nil
---@return { job_id: integer, cancel: fun() }|nil
function M.request(method, url, data, callback, ctx)
	local request_headers, auth_err = build_headers(data ~= nil)
	if auth_err then
		callback(nil, auth_err)
		return nil
	end

	local body = data and vim.json.encode(data)
	local full_url = request_url(url)
	local message, log = log_request(method, full_url, ctx)

	return http.curl_request(method, full_url, request_headers, body, function(result, err)
		if result then
			local api_err = api_error_message(result)
			if api_err then
				api_err = sanitize_error(api_err)
				logger.logerror(message .. " failed", vim.tbl_extend("force", {}, log, { error = api_err }))
				callback(nil, api_err)
				return
			end
		end

		if err then
			local safe_err = sanitize_error(err)
			logger.logerror(message .. " failed", vim.tbl_extend("force", {}, log, { error = safe_err }))
			callback(nil, safe_err)
			return
		end

		if type(result) ~= "table" then
			logger.logerror(
				message .. " failed",
				vim.tbl_extend("force", {}, log, { error = "Response is not a JSON object" })
			)
			callback(nil, "Bitbucket response is not a JSON object")
			return
		end

		if method ~= "GET" and not url:find("/pullrequests/", 1, true) then
			-- Pull request writes affect no cached reads. Everything else clears.
			M.clear_cache()
		end
		callback(result, nil)
	end)
end

---@param url string
---@param on_done fun(result: { values: table[] }|nil, err: string|nil)
---@param ctx table|nil
---@return { cancel: fun() }
function M.fetch_all_values(url, on_done, ctx)
	local values = {}
	local current
	local cancelled = false

	local function fetch_page(page_url)
		if cancelled then
			return
		end
		current = M.request("GET", page_url, nil, function(result, err)
			if cancelled then
				return
			end
			if err then
				on_done(nil, err)
				return
			end
			vim.list_extend(values, result.values or {})
			local next_url = type(result.next) == "string" and result.next or ""
			if next_url == "" then
				on_done({ values = values }, nil)
				return
			end
			fetch_page(next_url)
		end, ctx)
	end

	fetch_page(url)
	return {
		cancel = function()
			cancelled = true
			if current then
				current.cancel()
			end
		end,
	}
end

---@param method string "GET"|"POST"|"PUT"|"DELETE"
---@param url string Full URL or endpoint
---@param headers table|nil Optional headers (will merge with auth headers)
---@param callback fun(text: string|nil, err: string|nil, status?: integer)
---@param ctx table|nil
---@return { job_id: integer, cancel: fun() }|nil
function M.request_text(method, url, headers, callback, ctx)
	local request_headers, auth_err = build_headers(false)
	if auth_err then
		callback(nil, auth_err)
		return nil
	end

	local full_url = request_url(url)
	local message, log = log_request(method, full_url, ctx)

	request_headers = vim.tbl_extend("force", request_headers, headers or {})
	return http.curl_text_request(method, full_url, request_headers, nil, function(text, err, status)
		if err then
			local safe_err = sanitize_error(err)
			logger.logerror(message .. " failed", vim.tbl_extend("force", {}, log, { error = safe_err }))
			callback(nil, safe_err, status)
			return
		end

		if method ~= "GET" and not url:find("/pullrequests/", 1, true) then
			-- Pull request writes affect no cached reads. Everything else clears.
			M.clear_cache()
		end
		callback(text, nil, status)
	end)
end

return M
