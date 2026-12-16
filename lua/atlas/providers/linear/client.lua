local M = {}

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

-- A config token wins; the env var only fills in when the config has none.
---@return any key, "config"|"env"|nil source
function M.token()
	local token = provider_options().token
	if type(token) == "string" and token ~= "" then
		return token, "config"
	end
	local env = vim.env.ATLAS_LINEAR_API_KEY
	if env ~= nil and env ~= "" then
		return env, "env"
	end
	return token, nil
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
function M.set_cache(key, value)
	local ttl = cache_ttl()
	if ttl > 0 then
		memory_cache.set(key, value, ttl)
	end
end

---@param errors any
---@return string|nil
local function graphql_error(errors)
	errors = json.nilify(errors)
	if errors == nil then
		return nil
	end
	if type(errors) ~= "table" then
		return "Linear GraphQL request failed"
	end
	local messages = {}
	for _, err in ipairs(errors) do
		local message = json.safe_str(json.safe_table(err).message)
		table.insert(messages, message or "Linear GraphQL request failed")
	end
	if #messages > 0 then
		return table.concat(messages, "; ")
	end
	if next(errors) ~= nil then
		return "Linear GraphQL request failed"
	end
	return nil
end

---@param query string
---@param variables table|nil
---@param on_done fun(result: table|nil, err: string|nil)
---@param ctx table|nil
---@return { job_id: integer, cancel: fun() }|nil
function M.graphql(query, variables, on_done, ctx)
	local token = M.token()
	if type(token) ~= "string" or token == "" or token:find("[%s%c]") then
		on_done(nil, "Missing or invalid Linear API key (providers.linear.token or ATLAS_LINEAR_API_KEY)")
		return nil
	end

	local payload = { query = query }
	if variables ~= nil and type(variables) ~= "table" then
		on_done(nil, "Linear request payload is invalid")
		return nil
	end
	if variables ~= nil and next(variables) ~= nil then
		payload.variables = variables
	end
	local ok, encoded = pcall(vim.json.encode, payload)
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
		encoded,
		function(result, err)
			result = json.nilify(result)
			-- Linear answers validation and auth errors with HTTP 400 and a GraphQL errors body.
			if err and type(result) == "table" then
				err = graphql_error(result.errors) or err
			elseif not err then
				if type(result) ~= "table" then
					err = "Linear response is not a JSON object"
				else
					err = graphql_error(result.errors)
					if not err and type(json.nilify(result.data)) ~= "table" then
						err = "Linear response is missing GraphQL data"
					end
				end
			end
			if err then
				logger.logerror(message .. " failed", vim.tbl_extend("force", {}, log, { error = tostring(err) }))
				on_done(nil, err)
				return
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
	return http.download(url, own and { Authorization = M.token() } or {}, on_done)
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
