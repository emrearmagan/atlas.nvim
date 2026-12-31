local config = require("atlas.config")

describe("gitlab oauth adapter", function()
	before_each(function()
		config.options = {
			providers = {
				gitlab = {
					auth_method = "oauth",
					base_url = "https://gitlab.test:8443",
					oauth = { client_id = "client-123" },
				},
			},
		}
		stub(require("atlas.core.oauth"), "login", function(_, _, callback)
			callback(nil, "access_denied: The resource owner or authorization server denied the request.")
		end)
	end)

	it("builds endpoints from the configured base url", function()
		local oauth = require("atlas.providers.gitlab.oauth")
		local source, err = oauth.source()

		assert.is_nil(err)
		assert.equal("gitlab", source.id)
		assert.equal("gitlab.test:8443", source.host)
		assert.equal("client-123", source.client_id)
		assert.same({ "api" }, source.scopes)
		assert.equal("https://gitlab.test:8443/oauth/authorize_device", source.device_url)
		assert.equal("https://gitlab.test:8443/oauth/token", source.token_url)
	end)

	it("reports missing oauth configuration", function()
		config.options.providers.gitlab = { base_url = "https://gitlab.test", oauth = { client_id = "client-123" } }
		local oauth = require("atlas.providers.gitlab.oauth")
		local source, err = oauth.source()

		assert.is_nil(source)
		assert.equal('providers.gitlab.auth_method is not "oauth"', err)
	end)

	it("reports a missing client id", function()
		---@diagnostic disable-next-line: missing-fields
		config.options.providers.gitlab.oauth = {}
		local oauth = require("atlas.providers.gitlab.oauth")
		local source, err = oauth.source()

		assert.is_nil(source)
		assert.equal("Missing providers.gitlab.oauth.client_id", err)
	end)

	it("explains a rejected oauth application", function()
		local oauth = require("atlas.providers.gitlab.oauth")
		local err

		oauth.login({}, function(_, login_err)
			err = login_err
		end)

		assert.equal(
			"GitLab denied the sign-in. If you did not deny it yourself, make sure the OAuth application is not Confidential.",
			err
		)
	end)
end)

describe("gitlab oauth client", function()
	local requests, downloads, oauth_ensure

	before_each(function()
		config.options =
			{ providers = { gitlab = { base_url = "https://gitlab.test", token = "pat-1", auth_method = "token" } } }
		requests, downloads = {}, {}
		oauth_ensure = function(callback)
			callback("oauth-token")
		end

		local http = require("atlas.core.http")
		stub(http, "curl_request", function(method, url, headers, _, callback)
			local request = { method = method, url = url, headers = headers, callback = callback }
			table.insert(requests, request)
			return {
				job_id = #requests,
				cancel = function() end,
			}
		end)
		stub(http, "download", function(url, headers, callback)
			table.insert(downloads, { url = url, headers = headers, callback = callback })
			return {
				job_id = #downloads,
				cancel = function() end,
			}
		end)
		stub(require("atlas.providers.gitlab.oauth"), "ensure", function(callback)
			return oauth_ensure(callback)
		end)
	end)

	it("keeps the personal access token header by default", function()
		local client = require("atlas.providers.gitlab.client")
		local result, err

		client.request("GET", "/user", nil, function(value, request_err)
			result, err = value, request_err
		end)

		assert.equal(1, #requests)
		assert.equal("pat-1", requests[1].headers["PRIVATE-TOKEN"])
		assert.is_nil(requests[1].headers.Authorization)

		requests[1].callback({ username = "demo" }, nil, 200)
		assert.same({ username = "demo" }, result)
		assert.is_nil(err)
	end)

	it("uses a bearer token when oauth is enabled", function()
		config.options.providers.gitlab = { base_url = "https://gitlab.test", auth_method = "oauth" }
		local client = require("atlas.providers.gitlab.client")

		client.request("GET", "/user", nil, function() end)

		assert.equal(1, #requests)
		assert.equal("Bearer oauth-token", requests[1].headers.Authorization)
		assert.is_nil(requests[1].headers["PRIVATE-TOKEN"])
	end)

	it("reports a missing oauth session without a request", function()
		config.options.providers.gitlab = { base_url = "https://gitlab.test", auth_method = "oauth" }
		oauth_ensure = function(callback)
			callback(nil, "Not signed in to gitlab. Run :Atlas auth gitlab")
		end
		local client = require("atlas.providers.gitlab.client")
		local err

		client.request("GET", "/user", nil, function(_, request_err)
			err = request_err
		end)

		assert.equal(0, #requests)
		assert.equal("Not signed in to gitlab. Run :Atlas auth gitlab", err)
	end)

	it("reports missing credentials in token mode", function()
		config.options.providers.gitlab = { base_url = "https://gitlab.test" }
		local client = require("atlas.providers.gitlab.client")
		local err

		client.request("GET", "/user", nil, function(_, request_err)
			err = request_err
		end)

		assert.equal(0, #requests)
		assert.equal("Missing GitLab credentials in config", err)
	end)

	it("downloads upload images with the oauth bearer token", function()
		config.options.providers.gitlab = { base_url = "https://gitlab.test", auth_method = "oauth" }
		local client = require("atlas.providers.gitlab.client")

		client.download_image(
			"https://gitlab.test/group/project/uploads/abcdef/logo.png",
			"group/project",
			function() end
		)

		assert.equal(1, #downloads)
		assert.equal("Bearer oauth-token", downloads[1].headers.Authorization)
		assert.equal("https://gitlab.test/api/v4/projects/group%2Fproject/uploads/abcdef/logo.png", downloads[1].url)
	end)
end)
