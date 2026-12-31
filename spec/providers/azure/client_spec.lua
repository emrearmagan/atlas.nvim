local client = require("atlas.providers.azure.client")
local config = require("atlas.config")
local http = require("atlas.core.http")

describe("Azure client HTTP contract", function()
	local response, response_error, status, headers, captured, reply

	before_each(function()
		config.options = { providers = { azure = { base_url = "https://dev.azure.com/acme/", token = "test-token" } } }
		response, response_error, status, headers = { value = {} }, nil, 200, { ["x-ms-continuationtoken"] = "next" }
		reply = nil
		stub(http, "curl_request", function(method, url, request_headers, body, callback, opts)
			captured = { method = method, url = url, headers = request_headers, body = body, opts = opts }
			if reply then
				callback(reply(url, opts))
			else
				callback(response, response_error, status, headers)
			end
		end)
	end)

	it("sends authenticated requests with the API version", function()
		client.request("GET", "/_apis/git/repositories?top=1", nil, function(result, err)
			assert.equal(response, result)
			assert.is_nil(err)
		end)
		assert.equal("https://dev.azure.com/acme/_apis/git/repositories?top=1&api-version=7.1", captured.url)
		assert.equal("Basic OnRlc3QtdG9rZW4=", captured.headers.Authorization)
	end)

	it("follows encoded continuation tokens and combines pages", function()
		local urls = {}
		reply = function(url, opts)
			assert.is_true(opts.response_headers)
			table.insert(urls, url)
			return { value = { #urls } }, nil, 200, #urls == 1 and { ["x-ms-continuationtoken"] = "next/page" } or {}
		end
		local values
		client.fetch_all("/_apis/projects", { stateFilter = "all" }, {}, function(result, err)
			assert.is_nil(err)
			values = result
		end)
		assert.same({ 1, 2 }, values)
		assert.equal("https://dev.azure.com/acme/_apis/projects?$top=100&stateFilter=all&api-version=7.1", urls[1])
		assert.equal(
			"https://dev.azure.com/acme/_apis/projects?$top=100&continuationToken=next%2Fpage&stateFilter=all&api-version=7.1",
			urls[2]
		)
	end)

	it("retains version overrides, patch content type and transport errors", function()
		response, response_error, status = nil, "HTTP 400", 400
		local received_error
		client.request("PATCH", "/_apis/wit/workitems/42", {}, function(result, err)
			received_error = err
			assert.is_nil(result)
		end, nil, { api_version = "7.1-preview.4", content_type = "application/json-patch+json" })
		assert.equal("HTTP 400", received_error)
		assert.equal("PATCH", captured.method)
		assert.equal("application/json-patch+json", captured.headers["Content-Type"])
		assert.equal("https://dev.azure.com/acme/_apis/wit/workitems/42?api-version=7.1-preview.4", captured.url)
	end)

	it("shows the Azure error message instead of the raw error body", function()
		response, response_error, status =
			{ message = "TF401232: Work item 42 does not exist." }, "HTTP 404: {...}", 404
		local received_error
		client.request("GET", "/_apis/wit/workitems/42", nil, function(result, err)
			received_error = err
			assert.is_nil(result)
		end)
		assert.equal("TF401232: Work item 42 does not exist.", received_error)
	end)

	it("falls back to the Azure CLI token when no token is set", function()
		config.options.providers.azure.token = nil
		stub(vim.fn, "executable", 1)
		stub(vim, "system", function(_, _, on_exit)
			on_exit({ code = 0, stdout = vim.json.encode({ accessToken = "entra", expires_on = os.time() + 3600 }) })
		end)
		client.request("GET", "/_apis/projects", nil, function(_, err)
			assert.is_nil(err)
		end)
		vim.wait(0)
		assert.equal("Bearer entra", captured.headers.Authorization)
	end)
end)
