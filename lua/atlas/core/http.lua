local M = {}

-- Lots of views can throw a curl party so here is that
local MAX_CONCURRENT_REQUESTS = 10
local MAX_REDIRECTS = 3
local running = 0
local queue = {}

local function drain()
	while running < MAX_CONCURRENT_REQUESTS and #queue > 0 do
		table.remove(queue, 1)()
	end
end

local function release_slot()
	running = running - 1
	vim.schedule(drain)
end

---@param value any
---@return string
local function one_line(value)
	local s = tostring(value or ""):gsub("[\r\n]+", " | ")
	return s
end

---@param value string
---@return string
local function curl_config_value(value)
	local escaped = value
		:gsub("\\", "\\\\")
		:gsub('"', '\\"')
		:gsub("\t", "\\t")
		:gsub("\n", "\\n")
		:gsub("\r", "\\r")
		:gsub("\v", "\\v")
	return '"' .. escaped .. '"'
end

---@param url string
---@return string
local function origin(url)
	return (url:match("^%a[%w+.-]*://[^/?#]+") or ""):lower()
end

---@class AtlasCurlOptions
---@field follow? boolean
---@field response_headers? boolean
---@field output? string
---@field file? { path: string, field?: string } Sent as the body, or as a multipart field when `field` is set

---@param method string
---@param url string
---@param headers table<string, string>
---@param data? string
---@param opts AtlasCurlOptions
---@param callback fun(body?: string, status?: integer|nil, err?: string, headers?: table<string, string>)
---@return { job_id: integer, cancel: fun() }
local function curl_fetch(method, url, headers, data, opts, callback)
	local config = {
		"silent",
		"show-error",
		"globoff",
		"connect-timeout = 10",
		"max-time = 60",
		"request = " .. curl_config_value(method),
	}
	if data then
		table.insert(config, "data-raw = " .. curl_config_value(data))
	end

	if opts.file and opts.file.field then
		table.insert(config, "form = " .. curl_config_value(opts.file.field .. "=@" .. opts.file.path))
	elseif opts.file then
		table.insert(config, "data-binary = " .. curl_config_value("@" .. opts.file.path))
	end

	if opts.output then
		table.insert(config, "output = " .. curl_config_value(opts.output))
	end

	local write_out = "__ATLAS_HTTP_CODE:%{http_code} %{redirect_url}"
	if opts.response_headers then
		write_out = write_out .. "\n__ATLAS_HTTP_HEADERS:%{header_json}"
	end
	table.insert(config, "write-out = " .. curl_config_value(write_out))

	local current_url, current_headers, redirects = url, headers or {}, 0
	local function config_input()
		local lines = vim.list_extend({}, config)
		for key, value in pairs(current_headers) do
			table.insert(lines, "header = " .. curl_config_value(string.format("%s: %s", key, value)))
		end
		table.insert(lines, "url = " .. curl_config_value(current_url))
		return table.concat(lines, "\n") .. "\n"
	end

	local args = { "curl", "--config", "-" }

	local out = {}
	local err_out = {}
	local cancelled = false
	local input_error
	local handle = { job_id = -1 }
	local start

	local job_opts = {
		stdout_buffered = true,
		stderr_buffered = true,
		on_stdout = function(_, response)
			if response then
				vim.list_extend(out, response)
			end
		end,
		on_stderr = function(_, response)
			if response then
				vim.list_extend(err_out, response)
			end
		end,
		on_exit = function(_, code)
			release_slot()
			vim.schedule(function()
				if cancelled or input_error then
					return
				end

				local raw = table.concat(out, "\n")
				local stderr_text = table.concat(err_out, "\n")

				if code ~= 0 then
					local err = "curl exited with code " .. tostring(code)
					if stderr_text ~= "" then
						err = err .. ": " .. one_line(stderr_text)
					end
					callback(nil, nil, err)
					return
				end

				if raw == "" then
					callback(nil, nil, "Empty response from server")
					return
				end

				local response_headers = nil
				local headers_start, _, header_json = raw:find("\n__ATLAS_HTTP_HEADERS:(.*)$")
				if headers_start ~= nil then
					raw = raw:sub(1, headers_start - 1)
					local ok, parsed = pcall(vim.json.decode, header_json)
					if ok and type(parsed) == "table" then
						response_headers = {}
						for key, values in pairs(parsed) do
							response_headers[key] = values[1]
						end
					end
				end

				local body = raw
				local http_status = nil
				local marker_start, _, status_str, redirect = raw:find("__ATLAS_HTTP_CODE:(%d+) ?(%S*)%s*$")
				if marker_start ~= nil then
					body = raw:sub(1, marker_start - 1)
					http_status = tonumber(status_str)
				end

				-- curl's --location would send PRIVATE-TOKEN to any host, so we follow redirects ourselves.
				if opts.follow and redirect and redirect ~= "" then
					if redirects == MAX_REDIRECTS then
						callback(nil, http_status, "Too many redirects")
						return
					end
					redirects = redirects + 1
					current_url = redirect
					-- Headers only go back to the original host. Another host or a switch to plain http gets none.
					current_headers = origin(redirect) == origin(url) and headers or {}
					out, err_out = {}, {}
					table.insert(queue, start)
					drain()
					return
				end

				callback(body, http_status, nil, response_headers)
			end)
		end,
	}
	function start()
		if cancelled then
			return
		end
		running = running + 1
		local started, result = pcall(vim.fn.jobstart, args, job_opts)
		local job_id = started and result or -1
		handle.job_id = job_id
		if job_id <= 0 then
			release_slot()
			local err = started and "Failed to start curl" or one_line(result)
			vim.schedule(function()
				if cancelled then
					return
				end
				callback(nil, nil, err)
			end)
		else
			local sent, err = pcall(function()
				assert(vim.fn.chansend(job_id, config_input()) > 0, "Failed to send curl configuration")
				vim.fn.chanclose(job_id, "stdin")
			end)
			if not sent then
				input_error = one_line(err)
				pcall(vim.fn.jobstop, job_id)
				vim.schedule(function()
					if not cancelled then
						callback(nil, nil, input_error)
					end
				end)
			end
		end
	end

	function handle.cancel()
		cancelled = true
		if handle.job_id > 0 then
			pcall(vim.fn.jobstop, handle.job_id)
		end
	end

	table.insert(queue, start)
	drain()
	return handle
end

---@param method string HTTP method (GET, POST, PUT, DELETE)
---@param url string Full URL
---@param headers table<string, string> HTTP headers
---@param data? string JSON data for POST/PUT
---@param callback fun(result?: table, err?: string, status?: integer, headers?: table<string, string>) result is the decoded error body on non-2xx
---@param opts? { response_headers?: boolean, file?: { path: string, field?: string } }
---@return { job_id: integer, cancel: fun() }
function M.curl_request(method, url, headers, data, callback, opts)
	opts = opts or {}
	local fetch_opts = { follow = method == "GET", response_headers = opts.response_headers, file = opts.file }
	return curl_fetch(method, url, headers, data, fetch_opts, function(body, http_status, err, response_headers)
		if err ~= nil then
			callback(nil, err, http_status)
			return
		end

		if body == nil or body == "" then
			if http_status ~= nil and http_status >= 200 and http_status < 300 then
				callback({}, nil, http_status, response_headers)
				return
			end
			callback(nil, string.format("HTTP %s", tostring(http_status or "?")), http_status)
			return
		end

		if http_status ~= nil and (http_status < 200 or http_status >= 300) then
			local ok, error_body = pcall(vim.json.decode, body)
			if not ok then
				error_body = nil
			end

			local response_text = body:match("^%s*<") and body:gsub("<[^>]*>", " ") or body
			response_text = response_text:gsub("%s+", " ")
			response_text = vim.trim(response_text):sub(1, 400)
			if response_text == "" then
				callback(error_body, string.format("HTTP %d", http_status), http_status)
			else
				callback(error_body, string.format("HTTP %d: %s", http_status, response_text), http_status)
			end
			return
		end

		local ok, result = pcall(vim.json.decode, body)
		if not ok then
			callback(
				nil,
				string.format(
					"Failed to parse JSON response (HTTP %s): %s",
					tostring(http_status or "?"),
					one_line(result)
				),
				http_status
			)
			return
		end

		callback(result, nil, http_status, response_headers)
	end)
end

---@param method string
---@param url string
---@param headers table<string, string>
---@param data? string
---@param callback fun(result?: string, err?: string, status?: integer)
---@return { job_id: integer, cancel: fun() }
function M.curl_text_request(method, url, headers, data, callback)
	return curl_fetch(method, url, headers, data, { follow = method == "GET" }, function(body, http_status, err)
		if err ~= nil then
			callback(nil, err, http_status)
			return
		end

		if http_status ~= nil and (http_status < 200 or http_status >= 300) then
			callback(nil, string.format("HTTP %d", http_status), http_status)
			return
		end

		callback(body or "", nil, http_status)
	end)
end

---@param url string
---@param headers table<string, string>
---@param callback fun(content?: string, err?: string)
---@return { job_id: integer, cancel: fun() }
function M.download(url, headers, callback)
	local path = vim.fn.tempname()
	return curl_fetch("GET", url, headers, nil, { follow = true, output = path }, function(_, http_status, err)
		local file = io.open(path, "rb")
		local content = file and file:read("*a")
		if file then
			file:close()
			os.remove(path)
		end

		if err ~= nil then
			callback(nil, err)
		elseif http_status ~= nil and (http_status < 200 or http_status >= 300) then
			callback(nil, string.format("HTTP %d", http_status))
		elseif not content then
			callback(nil, "Unable to read the download")
		else
			callback(content)
		end
	end)
end

---@param url string
---@param headers table<string, string>
---@param callback fun(location?: string, err?: string)
---@return { job_id: integer, cancel: fun() }
function M.redirect_location(url, headers, callback)
	local opts = { response_headers = true, output = "/dev/null" }
	return curl_fetch("GET", url, headers, nil, opts, function(_, _, err, response_headers)
		callback(response_headers and response_headers.location, err)
	end)
end

return M
