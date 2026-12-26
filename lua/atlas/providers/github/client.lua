local M = {}

local cache = require("atlas.core.cache")
local config = require("atlas.config")
local http = require("atlas.core.http")
local logger = require("atlas.core.logger")
local memory = require("atlas.core.memory_cache")
local swr = require("atlas.core.swr")
local request_scope = require("atlas.core.requests")

local DEFAULT_HOST = "github.com"
local DEFAULT_CACHE_TTL = 300

---@return string
function M.hostname()
	local options = config.provider_options("github") or {}
	local hostname = options.hostname
	if hostname == nil or hostname == "" then
		hostname = vim.env.GH_HOST
	end
	if hostname == nil or hostname == "" then
		return DEFAULT_HOST
	end

	return (vim.trim(hostname):lower():gsub("^%a+://", ""):gsub("/.*$", ""))
end

---@param key string
---@return string
local function cache_key(key)
	return "github:" .. M.hostname() .. ":" .. key
end

---@param args string[]
---@return boolean
local function is_write(args)
	if args[1] ~= "api" then
		return not vim.tbl_contains(args, "--json")
	end

	local graphql, has_fields = false, false
	for i, arg in ipairs(args) do
		if arg == "-X" then
			return args[i + 1] ~= "GET"
		end
		if arg:match("^query=%s*mutation") then
			return true
		end
		graphql = graphql or arg == "graphql"
		has_fields = has_fields or arg == "-f" or arg == "-F"
	end
	return has_fields and not graphql
end

---@param store table
---@param key string
---@return any|nil, boolean
local function get_cached(store, key)
	local entry = store.get(key)
	if entry and entry.value ~= nil then
		return entry.value, true
	end
	return nil, false
end

---@param err string|nil
---@return string
local function sanitize_error(err)
	if not err or err == "" then
		return "Unknown error"
	end
	return (err:gsub("\n", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

---@return boolean
function M.is_enterprise_server()
	return M.hostname() ~= DEFAULT_HOST
end

---@return boolean
local function oauth_enabled()
	return (config.provider_options("github") or {}).auth_method == "oauth"
end

---gh reads GH_TOKEN for github.com, ghe.com tenants, and github.localhost, and
---GH_ENTERPRISE_TOKEN for every other host.
---@param host string
---@return string
local function token_env(host)
	if host == DEFAULT_HOST or host == "github.localhost" or host:match("%.ghe%.com$") ~= nil then
		return "GH_TOKEN"
	end
	return "GH_ENTERPRISE_TOKEN"
end

---@return number
local function cache_ttl()
	local options = config.provider_options("github") or {}
	return tonumber(options.cache_ttl) or DEFAULT_CACHE_TTL
end

---@param key string
---@return any|nil, boolean
function M.get_cache(key)
	if cache_ttl() <= 0 then
		return nil, false
	end
	return get_cached(memory, cache_key(key))
end

---@param key string
---@param value any
---@param ttl number|nil
function M.set_cache(key, value, ttl)
	if cache_ttl() <= 0 then
		return
	end
	memory.set(cache_key(key), value, ttl or cache_ttl())
end

---@param key string
---@return any|nil, boolean
function M.get_persistent_cache(key)
	if cache_ttl() <= 0 then
		return nil, false
	end
	return get_cached(cache, cache_key(key))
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
	memory.clear_prefix(cache_key(""))
	cache.clear_prefix(cache_key(""))
end

---Clears memory and persistent entries under the relative key prefix.
---@param prefix string Prefix relative to the provider cache namespace.
function M.invalidate(prefix)
	local full = cache_key(prefix)
	memory.clear_prefix(full)
	cache.clear_prefix(full)
end

---Derives the cache prefixes a write to the gh arguments invalidates.
---An empty list means the write affects no cached reads.
---Returns nil when the scope is unknown. The caller then clears everything.
---@param args string[]
---@return string[]|nil
function M.write_prefixes(args)
	for _, arg in ipairs(args) do
		local owner_repo, number = arg:match("^repos/([^/]+/[^/]+)/issues/(%d+)/*$")
		if owner_repo then
			return {
				"github_issues:details:" .. owner_repo .. "#" .. number,
				"github_issues:conversation:" .. owner_repo .. "#" .. number,
			}
		end
		if arg:match("^repos/[^/]+/[^/]+/pulls/%d+") then
			return {}
		end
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

---@param args string[]
---@param parse_json boolean
---@param callback fun(result: any, err: string|nil, status?: integer)
---@param ctx table|nil
---@param token string|nil OAuth access token.
---@return { job_id: integer, cancel: fun() }|nil
local function exec(args, parse_json, callback, ctx, token)
	local hostname = M.hostname()
	local log = vim.tbl_extend("keep", {}, ctx or {})
	log.hostname = hostname
	local message = log.action or "GitHub CLI"
	log.action = nil
	logger.loginfo(message, log)

	if vim.fn.executable("gh") ~= 1 then
		logger.logerror(message .. " failed", vim.tbl_extend("force", {}, log, { error = "gh executable not found" }))
		vim.schedule(function()
			callback(nil, "gh CLI not found. Install from https://cli.github.com")
		end)
		return nil
	end

	local cmd = vim.list_extend({ "gh" }, args)
	local cancelled = false
	local function on_exit(result)
		vim.schedule(function()
			if cancelled then
				return
			end
			local stdout = result.stdout or ""
			local status
			if args[1] == "api" and vim.tbl_contains(args, "--include") then
				local headers, body = stdout:match("^(.-)\n\n(.*)$")
				if headers then
					status = tonumber(headers:match("^HTTP/%S+ (%d+)"))
					stdout = body
				end
			end
			if result.code ~= 0 then
				local err = sanitize_error(result.stderr)
				logger.logerror(
					message .. " failed",
					vim.tbl_extend("force", {}, log, { code = result.code, error = err })
				)
				callback(nil, err, status)
				return
			end
			if is_write(args) then
				local prefixes = M.write_prefixes(args)
				if prefixes then
					for _, prefix in ipairs(prefixes) do
						M.invalidate(prefix)
					end
				else
					M.clear_cache()
				end
			end

			if parse_json then
				stdout = vim.trim(stdout)
			end
			if stdout == "" then
				callback(nil, nil, status)
				return
			end

			if parse_json then
				local ok, parsed = pcall(vim.json.decode, stdout)
				if ok then
					callback(parsed, nil, status)
					return
				end
			end
			callback(stdout, nil, status)
		end)
	end

	local env = { GH_HOST = hostname }
	if token ~= nil then
		env[token_env(hostname)] = token
	end

	local started, handle = pcall(vim.system, cmd, { text = true, env = env }, on_exit)
	if not started then
		logger.logerror(message .. " failed", vim.tbl_extend("force", {}, log, { error = tostring(handle) }))
		vim.schedule(function()
			callback(nil, "Failed to start gh process")
		end)
		return nil
	end

	return {
		job_id = handle.pid,
		cancel = function()
			cancelled = true
			pcall(function()
				handle:kill(9)
			end)
		end,
	}
end

---@param args string[]
---@param parse_json boolean
---@param callback fun(result: any, err: string|nil, status?: integer)
---@param ctx table|nil
---@return { job_id: integer, cancel: fun() }|nil
local function run(args, parse_json, callback, ctx)
	if not oauth_enabled() then
		return exec(args, parse_json, callback, ctx)
	end

	local cancelled = false
	local inner
	local handle = {
		job_id = -1,
		cancel = function()
			cancelled = true
			if inner ~= nil then
				inner.cancel()
			end
		end,
	}

	local ensure_handle = require("atlas.providers.github.oauth").ensure(function(token, err)
		if cancelled then
			return
		end
		if token == nil then
			logger.logerror("GitHub OAuth token failed", vim.tbl_extend("force", {}, ctx or {}, { error = err }))
			vim.schedule(function()
				if not cancelled then
					callback(nil, err)
				end
			end)
			return
		end
		local process = exec(args, parse_json, callback, ctx, token)
		if process ~= nil then
			inner = process
			handle.job_id = process.job_id
		end
	end)
	if inner == nil then
		inner = ensure_handle
	end
	return handle
end

function M.gh(args, callback, ctx)
	return run(args, true, callback, ctx)
end

function M.gh_text(args, callback, ctx)
	return run(args, false, callback, ctx)
end

---@param url string
---@param _ref string|nil
---@param on_done fun(content?: string, err?: string)
---@return { cancel: fun() }
function M.download_image(url, _ref, on_done)
	local host = "https://" .. M.hostname() .. "/"
	if url:sub(1, #host) ~= host then
		return http.download(url, {}, on_done)
	end

	local scope = request_scope.new()
	if oauth_enabled() then
		scope.run(function(done)
			return require("atlas.providers.github.oauth").ensure(done)
		end, function(token, err)
			if not token then
				on_done(nil, err)
				return
			end
			scope.run(function(done)
				return http.download(url, { Authorization = "Bearer " .. token }, done)
			end, on_done)
		end)
		return scope
	end

	scope.run(function(done)
		return M.gh_text({ "auth", "token" }, done, { action = "Load image token" })
	end, function(token, err)
		if not token then
			on_done(nil, err)
			return
		end
		scope.run(function(done)
			return http.download(url, { Authorization = "token " .. vim.trim(token) }, done)
		end, on_done)
	end)
	return scope
end

---@param path string
---@param opts { repository?: string, issue?: IssueRef }
---@param on_done fun(url?: string, err?: string)
---@return { cancel: fun() }|nil
function M.upload_image(path, opts, on_done)
	if M.is_enterprise_server() then
		on_done(nil, "Image uploads aren't supported for GitHub Enterprise Server")
		return nil
	end

	local repository = opts.repository or opts.issue.key:match("^(.-)#%d+$")
	local extension = vim.fn.fnamemodify(path, ":e")
	local scope = request_scope.new()
	scope.run(function(done)
		return M.api("GET", "repos/" .. repository, done, { action = "Fetch repository ID" })
	end, function(repo, err)
		if not repo then
			on_done(nil, err)
			return
		end

		local url = string.format(
			"https://uploads.github.com/user-attachments/assets?name=%s&content_type=image/%s&repository_id=%s",
			vim.fn.fnamemodify(path, ":t"),
			extension == "jpg" and "jpeg" or extension,
			tostring(repo.id)
		)
		scope.run(function(done)
			local args = { "api", "-X", "POST", url, "-H", "Content-Type: application/octet-stream", "--input", path }
			return M.gh(args, done, { action = "Upload image", repository = repository })
		end, function(asset, upload_err)
			on_done(asset and asset.url, upload_err)
		end)
	end)
	return scope
end

function M.api(method, endpoint, callback, ctx)
	return M.gh(
		{ "api", "-X", method, endpoint },
		callback,
		vim.tbl_extend("keep", ctx or {}, {
			method = method,
			endpoint = endpoint,
		})
	)
end

return M
