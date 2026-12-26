local M = {}

local config = require("atlas.config")
local http = require("atlas.core.http")
local memory_cache = require("atlas.core.memory_cache")
local swr = require("atlas.core.swr")
local cache = require("atlas.core.cache")
local logger = require("atlas.core.logger")
local utils = require("atlas.core.utils")

local API_PATH = "/api/v4"

---@param value any
---@return string|nil
local function error_message(value)
	if value == nil or value == vim.NIL then
		return nil
	end
	if type(value) == "string" then
		return value
	end
	if type(value) == "table" then
		local parts = {}
		for key, messages in pairs(value) do
			if type(messages) == "table" then
				for _, message in ipairs(messages) do
					table.insert(parts, tostring(key) .. ": " .. tostring(message))
				end
			else
				table.insert(parts, tostring(key) .. ": " .. tostring(messages))
			end
		end
		if #parts > 0 then
			return table.concat(parts, "; ")
		end
	end
	return nil
end

---@param default_message string
---@param fields table
---@param ctx? table
local function log_request(default_message, fields, ctx)
	local log = vim.tbl_extend("keep", fields, ctx or {})
	local message = log.action or default_message
	log.action = nil
	logger.loginfo(message, log)
	return message, log
end

local function gitlab_config()
	return config.provider_options("gitlab") or {}
end

---@return boolean
local function oauth_enabled()
	return gitlab_config().auth_method == "oauth"
end

---@return string|nil
local function auth_error()
	local cfg = gitlab_config()
	if not cfg.base_url or cfg.base_url == "" then
		return "Missing GitLab credentials in config"
	end
	if oauth_enabled() then
		return nil
	end
	if not cfg.token or cfg.token == "" then
		return "Missing GitLab credentials in config"
	end
	return nil
end

---@return string
function M.base_url()
	local raw = tostring(gitlab_config().base_url or "")
	return (raw:gsub("/+$", ""))
end

---@param token string|nil OAuth access token.
---@return table<string, string>
local function build_headers(token)
	local headers = {
		["Content-Type"] = "application/json",
		Accept = "application/json",
	}
	if token ~= nil then
		headers.Authorization = "Bearer " .. token
	else
		headers["PRIVATE-TOKEN"] = tostring(gitlab_config().token or "")
	end
	return headers
end

---@return { job_id: integer, cancelled: boolean, inner: { cancel: fun() }|nil, cancel: fun() }
local function auth_handle()
	local handle = { job_id = -1, cancelled = false, inner = nil }
	handle.cancel = function()
		handle.cancelled = true
		if handle.inner ~= nil then
			pcall(handle.inner.cancel)
		end
	end
	return handle
end

---@param handle { job_id: integer, cancelled: boolean, inner: { cancel: fun() }|nil, cancel: fun() }
---@param start fun(headers: table<string, string>): { cancel: fun() }|nil
---@param on_error fun(err: string)
local function authorize(handle, start, on_error)
	local function ready(headers)
		if handle.cancelled then
			return
		end
		local inner = start(headers)
		if inner ~= nil then
			handle.inner = inner
		end
	end

	if not oauth_enabled() then
		local err = auth_error()
		if err ~= nil then
			on_error(err)
			return
		end
		ready(build_headers(nil))
		return
	end

	local ensure_handle = require("atlas.providers.gitlab.oauth").ensure(function(token, err)
		if handle.cancelled then
			return
		end
		if token == nil then
			on_error(err or "Not signed in to GitLab")
			return
		end
		ready(build_headers(token))
	end)
	if handle.inner == nil then
		handle.inner = ensure_handle
	end
end

---@return number
local function cache_ttl()
	return tonumber(gitlab_config().cache_ttl) or 300
end

---@param key string
---@return string
local function cache_key(key)
	return "gitlab:" .. key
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
	if entry and entry.value ~= nil then
		return entry.value, true
	end
	return nil, false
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

---Clears memory and persistent entries under the relative key prefix.
---@param prefix string Prefix relative to the provider cache namespace.
function M.invalidate(prefix)
	local full = cache_key(prefix)
	memory_cache.clear_prefix(full)
	cache.clear_prefix(full)
end

---Derives the cache prefixes a write to the endpoint invalidates.
---Returns nil when the scope is unknown. The caller then clears everything.
---@param endpoint string
---@return string[]|nil
local function write_prefixes(endpoint)
	local path, iid = endpoint:match("^/projects/(.+)/issues/(%d+)/")
	if path and iid then
		path = path:gsub("%%(%x%x)", function(hex)
			return string.char(tonumber(hex, 16))
		end)
		return { "issue-details:" .. path .. "#" .. iid, "discussions:" .. path .. "#" .. iid }
	end
	return nil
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

M.url_encode = utils.url_encode

---@param url string
---@param ref string|nil
---@param on_done fun(content?: string, err?: string)
---@return { job_id: integer, cancel: fun() }
function M.download_image(url, ref, on_done)
	local base = M.base_url()
	local path = url:sub(1, #base + 1) == base .. "/" and url:sub(#base + 1) or url
	local owner, secret, file = path:match("^/(.-)/?uploads/(%x+)/([^/?#]+)$")
	local project = ref and (ref:match("^(.-)#%d+$") or ref)
	local id = owner and owner ~= "" and (owner:match("^%-/project/(%d+)$") or owner) or project
	if not secret or not id then
		return http.download(url, {}, on_done)
	end

	local endpoint = string.format("%s/api/v4/projects/%s/uploads/%s/%s", base, M.url_encode(id), secret, file)
	local handle = auth_handle()
	authorize(handle, function(headers)
		return http.download(endpoint, headers, on_done)
	end, function(err)
		on_done(nil, err)
	end)
	return handle
end

---@param method string
---@param endpoint string
---@param data? table
---@param on_done fun(result: any, err: string|nil, status?: integer)
---@param ctx? table
---@param opts? { file?: string }
---@return { job_id: integer, cancel: fun() }|nil
function M.request(method, endpoint, data, on_done, ctx, opts)
	local payload
	if type(data) == "table" then
		local ok, encoded = pcall(vim.fn.json_encode, data)
		if not ok then
			logger.logerror("GitLab payload encode failed", {
				method = method,
				endpoint = endpoint,
				error = tostring(encoded),
			})
			on_done(nil, "Request payload is invalid")
			return nil
		end
		payload = encoded
	end

	local handle = auth_handle()
	authorize(handle, function(headers)
		local file = opts and opts.file
		if file then
			headers["Content-Type"] = nil
		end

		local message, log = log_request("GitLab request", { method = method, endpoint = endpoint }, ctx)
		return http.curl_request(
			method,
			M.base_url() .. API_PATH .. endpoint,
			headers,
			payload,
			function(result, err, status)
				if type(result) == "table" and not vim.islist(result) then
					local api_err = error_message(result.message) or error_message(result.error_description)
					if api_err == nil and result.error ~= nil and result.error ~= vim.NIL then
						api_err = tostring(result.error)
					end
					if api_err ~= nil then
						logger.logerror(message .. " failed", vim.tbl_extend("force", {}, log, { error = api_err }))
						on_done(nil, api_err, status)
						return
					end
				end

				if err then
					logger.logerror(message .. " failed", vim.tbl_extend("force", {}, log, { error = tostring(err) }))
					on_done(nil, err, status)
					return
				end

				if method ~= "GET" then
					local prefixes = write_prefixes(endpoint)
					if prefixes then
						for _, prefix in ipairs(prefixes) do
							M.invalidate(prefix)
						end
					else
						M.clear_cache()
					end
				end
				on_done(result, nil, status)
			end,
			{ file = file and { path = file, field = "file" } }
		)
	end, function(err)
		logger.logerror("GitLab auth missing", { error = err })
		on_done(nil, err)
	end)
	return handle
end

---@param path string
---@param opts { repository?: string, issue?: IssueRef }
---@param on_done fun(url?: string, err?: string)
---@return { job_id: integer, cancel: fun() }|nil
function M.upload_image(path, opts, on_done)
	local project = opts.repository or opts.issue.key:match("^(.-)#%d+$")
	return M.request("POST", "/projects/" .. M.url_encode(project) .. "/uploads", nil, function(result, err)
		on_done(result and result.url, err)
	end, { action = "Upload image", project = project }, { file = path })
end

---@param method string
---@param endpoint string
---@param on_done fun(result: string|nil, err: string|nil)
---@param ctx? table
---@return { job_id: integer, cancel: fun() }|nil
function M.request_text(method, endpoint, on_done, ctx)
	local handle = auth_handle()
	authorize(handle, function(headers)
		local message, log = log_request("GitLab request", { method = method, endpoint = endpoint }, ctx)
		return http.curl_text_request(method, M.base_url() .. API_PATH .. endpoint, headers, nil, function(result, err)
			if err then
				logger.logerror(message .. " failed", vim.tbl_extend("force", {}, log, { error = tostring(err) }))
				on_done(nil, err)
				return
			end
			on_done(result, nil)
		end)
	end, function(err)
		logger.logerror("GitLab auth missing", { error = err })
		on_done(nil, err)
	end)
	return handle
end

---@param query string
---@param variables? table
---@param on_done fun(result: any, err: string|nil)
---@param ctx? table
---@return { job_id: integer, cancel: fun() }|nil
function M.graphql(query, variables, on_done, ctx)
	local payload = vim.fn.json_encode({ query = query, variables = variables or vim.empty_dict() })
	local handle = auth_handle()
	authorize(handle, function(headers)
		local message, log = log_request("GitLab GraphQL", { transport = "graphql" }, ctx)
		return http.curl_request("POST", M.base_url() .. "/api/graphql", headers, payload, function(result, err)
			if type(result) == "table" and type(result.errors) == "table" and #result.errors > 0 then
				local graphql_err = tostring(result.errors[1].message or "GraphQL error")
				logger.logerror(message .. " failed", vim.tbl_extend("force", {}, log, { error = graphql_err }))
				on_done(nil, graphql_err)
				return
			end
			if err then
				logger.logerror(message .. " failed", vim.tbl_extend("force", {}, log, { error = tostring(err) }))
				on_done(nil, err)
				return
			end
			if query:match("^%s*mutation") then
				M.clear_cache()
			end
			on_done(type(result) == "table" and result.data or nil, nil)
		end)
	end, function(err)
		logger.logerror("GitLab auth missing", { error = err })
		on_done(nil, err)
	end)
	return handle
end

---@param endpoint string Endpoint without pagination parameters.
---@param on_done fun(result: table[]|nil, err: string|nil)
---@param ctx? table
---@return { cancel: fun() }
function M.fetch_all_pages(endpoint, on_done, ctx)
	local values = {}
	local current
	local cancelled = false
	local page = 1
	local separator = endpoint:find("?", 1, true) and "&" or "?"
	endpoint = endpoint .. separator .. "per_page=100"

	local function fetch_page()
		if cancelled then
			return
		end
		current = M.request("GET", string.format("%s&page=%d", endpoint, page), nil, function(result, err)
			if cancelled then
				return
			end
			if err or type(result) ~= "table" then
				on_done(nil, err or "Invalid paginated response")
				return
			end
			vim.list_extend(values, result)
			if #result < 100 then
				on_done(values, nil)
				return
			end
			page = page + 1
			fetch_page()
		end, ctx)
	end

	fetch_page()
	return {
		cancel = function()
			cancelled = true
			if current then
				current.cancel()
			end
		end,
	}
end

return M
