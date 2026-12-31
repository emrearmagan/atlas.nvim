local client = require("atlas.providers.linear.client")
local config = require("atlas.config")
local http = require("atlas.core.http")
local logger = require("atlas.core.logger")

describe("Linear client", function()
	local options, calls, logs, response, response_error, handle

	before_each(function()
		options, calls, logs = { token = "lin_api_secret" }, {}, {}
		config.options = { providers = { linear = options } }
		response, response_error = { data = { viewer = { id = "user-1" } } }, nil
		handle = { job_id = 42, cancel = function() end }
		stub(http, "curl_request", function(method, url, headers, body, on_done, opts)
			table.insert(calls, { method = method, url = url, headers = headers, body = body, opts = opts })
			on_done(response, response_error)
			return handle
		end)
		local function log(message, fields)
			table.insert(logs, { message = message, fields = fields })
		end
		stub(logger, "loginfo", log)
		stub(logger, "logerror", log)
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

	it("leaves out empty variables, which vim.json would send as an array", function()
		client.graphql("query { teams { nodes { id } } }", {}, function() end)
		assert.equal(vim.json.encode({ query = "query { teams { nodes { id } } }" }), calls[1].body)
	end)

	it("rejects missing and multiline API keys before starting HTTP", function()
		for _, token in ipairs({ "", "secret\nheader" }) do
			options.token = token
			local err
			assert.is_nil(client.graphql("query { viewer { id } }", nil, function(_, value)
				err = value
			end))
			assert.matches("providers.linear.token", err, 1, true)
		end
		options.token = nil
		client.graphql("query { viewer { id } }", nil, function(_, err)
			assert.matches("providers.linear.token", assert(err), 1, true)
		end)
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
		response, response_error = { errors = { { message = "Argument Validation Error" } } }, 'HTTP 400: {"errors":[]}'
		client.graphql("query { viewer { id } }", nil, function(result, err)
			assert.is_nil(result)
			assert.equal("Argument Validation Error", err)
		end)
	end)

	it("sends the API key only to Linear upload URLs", function()
		local downloads = {}
		stub(http, "download", function(url, headers, on_done)
			table.insert(downloads, { url = url, headers = headers })
			on_done("png")
			return handle
		end)
		client.download_image("https://uploads.linear.app/a/b/c", "ENG-1", function() end)
		client.download_image("https://example.com/c.png", "ENG-1", function() end)
		assert.equal("lin_api_secret", downloads[1].headers.Authorization)
		assert.same({}, downloads[2].headers)
	end)

	it("uploads an image to the signed URL and returns the asset URL", function()
		stub(vim.fn, "getfsize", 68)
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
		client.upload_image("/tmp/shot.PNG", { issue = { key = "ENG-1" } }, function(value, message)
			url, err = value, message
		end)

		assert.is_nil(err)
		assert.equal("https://uploads.linear.app/asset", url)
		for _, field in ipairs({ '"contentType":"image/png"', '"filename":"shot.PNG"', '"size":68' }) do
			assert.truthy(calls[1].body:find(field, 1, true))
		end
		assert.equal("PUT", calls[2].method)
		assert.equal("https://storage.example/signed", calls[2].url)
		assert.equal("image/png", calls[2].headers["Content-Type"])
		assert.equal("1", calls[2].headers["x-goog-meta"])
		assert.is_nil(calls[2].headers.Authorization)
		assert.same({ path = "/tmp/shot.PNG" }, calls[2].opts.file)
	end)
end)
