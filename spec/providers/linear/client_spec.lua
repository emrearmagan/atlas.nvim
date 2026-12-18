local dependencies = {
	"atlas.providers.linear.client",
	"atlas.config",
	"atlas.core.http",
	"atlas.core.memory_cache",
	"atlas.core.logger",
}

describe("Linear client", function()
	local saved, saved_env, options, calls, logs, client, response, handle

	before_each(function()
		saved_env = vim.env.ATLAS_LINEAR_API_KEY
		vim.env.ATLAS_LINEAR_API_KEY = nil
		saved = {}
		for _, name in ipairs(dependencies) do
			saved[name] = { loaded = package.loaded[name], preload = package.preload[name] }
			package.loaded[name] = nil
			package.preload[name] = nil
		end
		options, calls, logs = { token = "lin_api_secret" }, {}, {}
		response = { data = { viewer = { id = "user-1" } } }
		handle = { job_id = 42, cancel = function() end }
		package.loaded["atlas.config"] = {
			provider_options = function(id)
				assert.equal("linear", id)
				return options
			end,
		}
		package.loaded["atlas.core.http"] = {
			curl_request = function(method, url, headers, body, on_done)
				table.insert(calls, { method = method, url = url, headers = headers, body = body })
				on_done(response, nil)
				return handle
			end,
		}
		local function log(message, fields)
			table.insert(logs, { message = message, fields = fields })
		end
		package.loaded["atlas.core.logger"] = { loginfo = log, logerror = log }
		client = require("atlas.providers.linear.client")
	end)

	after_each(function()
		vim.env.ATLAS_LINEAR_API_KEY = saved_env
		for _, name in ipairs(dependencies) do
			package.loaded[name] = saved[name].loaded
			package.preload[name] = saved[name].preload
		end
	end)

	it("posts structured variables with a personal API key and unwraps data", function()
		local query = "query Issues($filter: IssueFilter) { issues(filter: $filter) { nodes { id } } }"
		local variables = { filter = { team = { key = { eq = "ENG" } } } }
		local result, err
		local request = client.graphql(query, variables, function(value, error_message)
			result, err = value, error_message
		end, { action = "Fetch issues" })

		assert.equal(handle, request)
		assert.equal(response.data, result)
		assert.is_nil(err)
		assert.equal("POST", calls[1].method)
		assert.equal("https://api.linear.app/graphql", calls[1].url)
		assert.equal("lin_api_secret", calls[1].headers.Authorization)
		assert.equal(vim.json.encode({ query = query, variables = variables }), calls[1].body)
		assert.is_nil(vim.json.encode(logs):find("lin_api_secret", 1, true))
	end)

	it("rejects missing, invalid, and multiline API keys before starting HTTP", function()
		for _, token in ipairs({ false, vim.NIL, "", " \t", "secret\nheader", 123 }) do
			options.token = token
			local err
			assert.is_nil(client.graphql("query { viewer { id } }", nil, function(_, value)
				err = value
			end))
			assert.matches("providers.linear.token", err, 1, true)
		end
		options.token = nil
		client.graphql("query { viewer { id } }", nil, function(_, err)
			assert.matches("providers.linear.token", err, 1, true)
		end)
		assert.equal(0, #calls)
	end)

	it("reads the API key from ATLAS_LINEAR_API_KEY when the config has none", function()
		vim.env.ATLAS_LINEAR_API_KEY = "lin_api_env"
		for _, token in ipairs({ vim.NIL, "" }) do
			options.token = token ~= vim.NIL and token or nil
			assert.same({ "lin_api_env", "env" }, { client.token() })
			client.graphql("query { viewer { id } }", nil, function() end, { action = "Viewer" })
			assert.equal("lin_api_env", calls[#calls].headers.Authorization)
		end
		assert.equal(2, #calls)
		assert.is_nil(vim.json.encode(logs):find("lin_api_env", 1, true))
	end)

	it("prefers the config token over ATLAS_LINEAR_API_KEY", function()
		vim.env.ATLAS_LINEAR_API_KEY = "lin_api_env"
		assert.same({ "lin_api_secret", "config" }, { client.token() })
		client.graphql("query { viewer { id } }", nil, function() end)
		assert.equal("lin_api_secret", calls[1].headers.Authorization)
	end)

	it("rejects whitespace in ATLAS_LINEAR_API_KEY", function()
		options.token = nil
		vim.env.ATLAS_LINEAR_API_KEY = "lin_api_env\n"
		local err
		assert.is_nil(client.graphql("query { viewer { id } }", nil, function(_, value)
			err = value
		end))
		assert.matches("ATLAS_LINEAR_API_KEY", err, 1, true)
		assert.equal(0, #calls)
	end)

	it("rejects partial GraphQL successes and includes each error", function()
		response.errors = { { message = "Access denied" }, { message = "Invalid filter" } }
		client.graphql("query { viewer { id } }", nil, function(result, err)
			assert.is_nil(result)
			assert.equal("Access denied; Invalid filter", err)
		end)
	end)

	it("reports the GraphQL errors of a non-2xx response", function()
		package.loaded["atlas.core.http"].curl_request = function(_, _, _, _, on_done)
			on_done({ errors = { { message = "Argument Validation Error" } } }, 'HTTP 400: {"errors":[]}')
		end
		client.graphql("query { viewer { id } }", nil, function(result, err)
			assert.is_nil(result)
			assert.equal("Argument Validation Error", err)
		end)
	end)

	it("treats JSON null data as an error and JSON null errors as success", function()
		for _, value in ipairs({ vim.NIL, { data = vim.NIL } }) do
			response = value
			client.graphql("query { viewer { id } }", nil, function(result, err)
				assert.is_nil(result)
				assert.is_string(err)
			end)
		end
		response = { data = { viewer = { id = "user-1" } }, errors = vim.NIL }
		client.graphql("query { viewer { id } }", nil, function(result, err)
			assert.equal(response.data, result)
			assert.is_nil(err)
		end)
	end)

	it("does not cache when cache_ttl is 0", function()
		options.cache_ttl = 0
		client.set_cache("linear:disabled", {})
		local value, hit = client.get_cache("linear:disabled")
		assert.is_nil(value)
		assert.is_false(hit)

		options.cache_ttl = 300
		value, hit = client.get_cache("linear:disabled")
		assert.is_nil(value)
		assert.is_false(hit)
	end)

	it("sends the API key only to Linear upload URLs", function()
		local downloads = {}
		package.loaded["atlas.core.http"].download = function(url, headers, on_done)
			table.insert(downloads, { url = url, headers = headers })
			on_done("png")
			return handle
		end
		client.download_image("https://uploads.linear.app/a/b/c", "ENG-1", function() end)
		client.download_image("https://example.com/c.png", "ENG-1", function() end)
		assert.equal("lin_api_secret", downloads[1].headers.Authorization)
		assert.same({}, downloads[2].headers)
	end)

	it("uploads an image to the signed URL and returns the asset URL", function()
		local fn = vim.fn
		vim.fn = setmetatable({
			fnamemodify = function(path, modifier)
				return modifier == ":e" and "PNG" or path:match("[^/]+$")
			end,
			getfsize = function()
				return 68
			end,
		}, { __index = fn })
		response = {
			data = {
				fileUpload = {
					success = true,
					uploadFile = {
						uploadUrl = "https://storage.example/signed",
						assetUrl = "https://uploads.linear.app/asset",
						headers = { { key = "x-goog-meta", value = "1" } },
					},
				},
			},
		}
		local url, err
		package.loaded["atlas.core.http"].curl_request = function(method, target, headers, body, on_done, opts)
			table.insert(calls, { method = method, url = target, headers = headers, body = body, opts = opts })
			on_done(method == "PUT" and {} or response, nil)
			return handle
		end
		client.upload_image("/tmp/shot.png", { issue = { key = "ENG-1" } }, function(value, message)
			url, err = value, message
		end)
		vim.fn = fn

		assert.is_nil(err)
		assert.equal("https://uploads.linear.app/asset", url)
		for _, field in ipairs({ '"contentType":"image/png"', '"filename":"shot.png"', '"size":68' }) do
			assert.truthy(calls[1].body:find(field, 1, true))
		end
		assert.equal("PUT", calls[2].method)
		assert.equal("https://storage.example/signed", calls[2].url)
		assert.equal("image/png", calls[2].headers["Content-Type"])
		assert.equal("1", calls[2].headers["x-goog-meta"])
		assert.is_nil(calls[2].headers.Authorization)
		assert.same({ path = "/tmp/shot.png" }, calls[2].opts.file)
	end)
end)
