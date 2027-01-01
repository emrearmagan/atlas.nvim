local M = {}

local cache = require("atlas.core.cache")
local config = require("atlas.config")
local http = require("atlas.core.http")
local json = require("atlas.core.json")
local logger = require("atlas.core.logger")
local memory_cache = require("atlas.core.memory_cache")
local request_scope = require("atlas.core.requests")

---@return AtlasLinearConfig
local function provider_options()
	return config.provider_options("linear") or {}
end

---@return number
local function cache_ttl()
	return tonumber(provider_options().cache_ttl) or 300
end

---@param key string
---@return any|nil, boolean
function M.get_cache(key)
	if cache_ttl() <= 0 then
		return nil, false
	end
	local entry = memory_cache.get(key)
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
	memory_cache.set(key, value, ttl or cache_ttl())
end

---@param key string
---@return any|nil, boolean
function M.get_persistent_cache(key)
	if cache_ttl() <= 0 then
		return nil, false
	end
	local entry = cache.get(key)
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
	cache.set(key, value, ttl or cache_ttl())
end

---@param query string
---@param variables table|nil
---@param on_done fun(result: table|nil, err: string|nil)
---@param ctx table|nil
---@return { job_id: integer, cancel: fun() }|nil
function M.graphql(query, variables, on_done, ctx)
	local token = provider_options().token
	if type(token) ~= "string" or token == "" or token:find("[%s%c]") then
		on_done(nil, "Missing or invalid Linear API key (providers.linear.token)")
		return nil
	end
	if variables and next(variables) == nil then
		variables = nil -- vim.json encodes {} as [], which Linear rejects.
	end
	local ok, payload = pcall(vim.json.encode, { query = query, variables = variables })
	if not ok then
		on_done(nil, "Linear request payload is invalid")
		return nil
	end

	local log = vim.tbl_extend("keep", { transport = "graphql" }, ctx or {})
	local message = log.action or "Linear GraphQL"
	log.action = nil
	logger.loginfo(message, log)
	return http.curl_request(
		"POST",
		"https://api.linear.app/graphql",
		{
			Authorization = token,
			["Content-Type"] = "application/json",
			Accept = "application/json",
		},
		payload,
		function(result, err)
			result = json.nilify(result)
			local errors = type(result) == "table" and json.nilify(result.errors)
			-- Linear answers validation and auth errors with HTTP 400 and a GraphQL errors body.
			if type(errors) == "table" and #errors > 0 then
				err = table.concat(
					vim.tbl_map(function(item)
						return json.safe_str(json.safe_table(item).message) or "GraphQL error"
					end, errors),
					"; "
				)
			elseif not err and (type(result) ~= "table" or type(json.nilify(result.data)) ~= "table") then
				err = "Linear response is missing GraphQL data"
			end
			if err then
				logger.logerror(message .. " failed", vim.tbl_extend("force", {}, log, { error = tostring(err) }))
				on_done(nil, err)
				return
			end
			if query:match("^%s*mutation") then
				memory_cache.clear_prefix("linear:")
			end
			on_done(result.data, nil)
		end
	)
end

---@param url string
---@param _ref string|nil
---@param on_done fun(content?: string, err?: string)
---@return { cancel: fun() }
function M.download_image(url, _ref, on_done)
	local own = url:match("^https://uploads%.linear%.app/")
	return http.download(url, own and { Authorization = provider_options().token } or {}, on_done)
end

local UPLOAD_MUTATION = [[
mutation FileUpload($contentType: String!, $filename: String!, $size: Int!) {
  fileUpload(contentType: $contentType, filename: $filename, size: $size) {
    success
    uploadFile { uploadUrl assetUrl headers { key value } }
  }
}
]]

---@param path string
---@param _opts { issue?: IssueRef }
---@param on_done fun(url?: string, err?: string)
---@return { cancel: fun() }|nil
function M.upload_image(path, _opts, on_done)
	local extension = vim.fn.fnamemodify(path, ":e"):lower()
	local content_type = "image/" .. (extension == "jpg" and "jpeg" or extension)
	local variables =
		{ contentType = content_type, filename = vim.fn.fnamemodify(path, ":t"), size = vim.fn.getfsize(path) }

	local scope = request_scope.new()
	scope.run(function(done)
		return M.graphql(UPLOAD_MUTATION, variables, done, { action = "Upload image" })
	end, function(data, err)
		local file = data and json.safe_table(json.safe_table(data.fileUpload).uploadFile)
		if not file or not json.safe_str(file.uploadUrl) then
			on_done(nil, err or "Linear returned no upload URL")
			return
		end

		local headers = { ["Content-Type"] = content_type, ["Cache-Control"] = "public, max-age=31536000" }
		for _, header in ipairs(json.safe_table(file.headers)) do
			headers[header.key] = header.value
		end
		scope.run(function(done)
			return http.curl_request("PUT", file.uploadUrl, headers, nil, done, { file = { path = path } })
		end, function(_, upload_err)
			if upload_err then
				on_done(nil, upload_err)
				return
			end
			on_done(file.assetUrl)
		end)
	end)
	return scope
end

return M
