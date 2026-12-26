local M = {}

local cache = require("atlas.core.cache")
local config = require("atlas.config")
local http = require("atlas.core.http")
local memory_cache = require("atlas.core.memory_cache")
local swr = require("atlas.core.swr")
local logger = require("atlas.core.logger")
local request_scope = require("atlas.core.requests")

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
	return "jira:" .. key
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
	local key = endpoint:match("^/issue/([^/?]+)/")
	if key then
		return {
			"issue-details:" .. key,
			"panel:comments:v2:" .. key,
			"panel:history:" .. key,
			"issues:",
		}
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

---@param url string
---@param issue_key string|nil
---@param on_done fun(content?: string, err?: string)
---@return { cancel: fun() }
function M.download_image(url, issue_key, on_done)
	local auth = { Authorization = build_headers().authorization }
	local media_id = url:match("^atlas%-media:(.+)$")
	if not media_id then
		local own = url:sub(1, #M.base_url() + 1) == M.base_url() .. "/"
		return http.download(url, own and auth or {}, on_done)
	end

	local scope = request_scope.new()
	scope.run(function(done)
		return M.request("GET", "/rest/api/3/issue/" .. tostring(issue_key) .. "?fields=attachment", nil, done)
	end, function(issue, err)
		if not issue then
			on_done(nil, err)
			return
		end

		-- The attachment list has no media IDs, only each attachment's content redirect does.
		local images = vim.tbl_filter(function(attachment)
			return vim.startswith(tostring(attachment.mimeType), "image/")
		end, issue.fields.attachment or {})
		local function find(index)
			local attachment = images[index]
			if not attachment then
				on_done(nil, "No attachment found for this image")
				return
			end
			scope.run(function(done)
				return http.redirect_location(attachment.content, auth, done)
			end, function(location)
				if location and location:find(media_id, 1, true) then
					scope.run(function(done)
						return http.download(attachment.content, auth, done)
					end, on_done)
					return
				end
				find(index + 1)
			end)
		end
		find(1)
	end)
	return scope
end

---@param path string
---@param opts { issue?: IssueRef }
---@param on_done fun(url?: string, err?: string)
---@return { cancel: fun() }|nil
function M.upload_image(path, opts, on_done)
	if M.is_server() then
		on_done(nil, "Image uploads aren't supported for Jira Server")
		return nil
	elseif not opts.issue then
		on_done(nil, "Images can only be added to existing issues")
		return nil
	end

	local auth = { Authorization = build_headers().authorization }
	local scope = request_scope.new()
	scope.run(function(done)
		return M.request("POST", "/issue/" .. opts.issue.key .. "/attachments", nil, done, {
			action = "Upload image",
			issue_key = opts.issue.key,
		}, { file = path })
	end, function(attachments, err)
		local attachment = attachments and attachments[1]
		if not attachment then
			on_done(nil, err or "Jira returned no attachment")
			return
		end

		scope.run(function(done)
			return http.redirect_location(attachment.content, auth, done)
		end, function(location, redirect_err)
			local media_id = location and location:match("/file/([^/]+)/binary")
			if not media_id then
				on_done(nil, redirect_err or "No media ID for the uploaded image")
				return
			end
			on_done("atlas-media:" .. media_id)
		end)
	end)
	return scope
end

---@param method string
---@param endpoint string Relative to the Jira API, or a full /rest/ path.
---@param data table|nil
---@param on_done fun(result: table|nil, err: string|nil)
---@param ctx table|nil   optional extra context merged into the request log line (e.g. { action, issue_key, ... })
---@param opts { file?: string }|nil
---@return { job_id: integer, cancel: fun() }|nil
function M.request(method, endpoint, data, on_done, ctx, opts)
	local auth_err = auth_error()
	if auth_err then
		logger.logerror("Jira auth missing", { error = auth_err })
		on_done(nil, auth_err)
		return nil
	end

	local path = endpoint:match("^/rest/") and endpoint or api_path() .. endpoint
	local url = M.base_url() .. path
	local file = opts and opts.file
	local headers = build_headers()
	if file then
		headers["Content-Type"] = nil
		headers["X-Atlassian-Token"] = "no-check"
	end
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
			local prefixes = write_prefixes(endpoint)
			if prefixes then
				for _, prefix in ipairs(prefixes) do
					M.invalidate(prefix)
				end
			else
				M.clear_cache()
			end
		end
		on_done(result, nil)
	end, { file = file and { path = file, field = "file" } })
end

return M
