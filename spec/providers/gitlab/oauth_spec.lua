describe("gitlab oauth adapter", function()
	local original_vim, original_modules
	local options

	local function save_module(name)
		original_modules[name] = { loaded = package.loaded[name], preload = package.preload[name] }
		package.loaded[name] = nil
		package.preload[name] = nil
	end

	before_each(function()
		original_vim = vim
		original_modules = {}
		for _, name in ipairs({
			"atlas.providers.gitlab.oauth",
			"atlas.providers.gitlab.client",
			"atlas.config",
			"atlas.core.oauth",
		}) do
			save_module(name)
		end

		options = { auth_method = "oauth", base_url = "https://gitlab.test:8443", oauth = { client_id = "client-123" } }

		package.loaded["atlas.config"] = {
			provider_options = function()
				return options
			end,
		}
		package.loaded["atlas.core.oauth"] = {
			login = function(_, _, callback)
				callback(nil, "invalid_client: Client authentication failed")
			end,
			ensure = function() end,
			load = function() end,
			clear = function() end,
		}
		package.loaded["atlas.providers.gitlab.client"] = {
			base_url = function()
				return options.base_url
			end,
		}
	end)

	after_each(function()
		_G.vim = original_vim
		for name, saved in pairs(original_modules) do
			package.loaded[name] = saved.loaded
			package.preload[name] = saved.preload
		end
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

	it("accepts scopes as a space separated string", function()
		options.oauth.scopes = "api read_user"
		local oauth = require("atlas.providers.gitlab.oauth")
		local source = assert(oauth.source())
		assert.same({ "api", "read_user" }, source.scopes)
	end)

	it("reports missing oauth configuration", function()
		options = { base_url = "https://gitlab.test", oauth = { client_id = "client-123" } }
		local oauth = require("atlas.providers.gitlab.oauth")
		local source, err = oauth.source()

		assert.is_nil(source)
		assert.equal('providers.gitlab.auth_method is not "oauth"', err)
	end)

	it("reports a missing client id", function()
		options.oauth = {}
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
			"GitLab rejected the OAuth application. Check providers.gitlab.oauth.client_id and that the application is not Confidential.",
			err
		)
	end)
end)

describe("gitlab oauth client", function()
	local original_vim, original_modules
	local options, requests, downloads, oauth_ensure

	local function save_module(name)
		original_modules[name] = { loaded = package.loaded[name], preload = package.preload[name] }
		package.loaded[name] = nil
		package.preload[name] = nil
	end

	before_each(function()
		original_vim = vim
		original_modules = {}
		for _, name in ipairs({
			"atlas.providers.gitlab.oauth",
			"atlas.providers.gitlab.client",
			"atlas.config",
			"atlas.core.http",
			"atlas.core.logger",
		}) do
			save_module(name)
		end

		options = { base_url = "https://gitlab.test", token = "pat-1", auth_method = "token" }
		requests, downloads = {}, {}
		oauth_ensure = function(callback)
			callback("oauth-token")
		end

		_G.vim = vim.tbl_extend("force", vim, {
			islist = function(value)
				return type(value) == "table" and #value > 0
			end,
			json = {
				encode = function()
					return "{}"
				end,
				decode = function()
					return {}
				end,
			},
			fn = vim.tbl_extend("force", vim.fn, {
				json_encode = function()
					return "{}"
				end,
			}),
		})

		package.loaded["atlas.config"] = {
			provider_options = function()
				return options
			end,
		}
		package.loaded["atlas.core.logger"] = {
			loginfo = function() end,
			logwarn = function() end,
			logerror = function() end,
		}
		package.loaded["atlas.core.http"] = {
			curl_request = function(method, url, headers, data, callback)
				local request = { method = method, url = url, headers = headers, data = data, callback = callback }
				table.insert(requests, request)
				return {
					job_id = #requests,
					cancel = function() end,
				}
			end,
			curl_text_request = function() end,
			download = function(url, headers, callback)
				table.insert(downloads, { url = url, headers = headers, callback = callback })
				return {
					job_id = #downloads,
					cancel = function() end,
				}
			end,
		}
		package.loaded["atlas.providers.gitlab.oauth"] = {
			ensure = function(callback)
				return oauth_ensure(callback)
			end,
		}
	end)

	after_each(function()
		_G.vim = original_vim
		for name, saved in pairs(original_modules) do
			package.loaded[name] = saved.loaded
			package.preload[name] = saved.preload
		end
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
		options = { base_url = "https://gitlab.test", auth_method = "oauth" }
		local client = require("atlas.providers.gitlab.client")

		client.request("GET", "/user", nil, function() end)

		assert.equal(1, #requests)
		assert.equal("Bearer oauth-token", requests[1].headers.Authorization)
		assert.is_nil(requests[1].headers["PRIVATE-TOKEN"])
	end)

	it("reports a missing oauth session without a request", function()
		options = { base_url = "https://gitlab.test", auth_method = "oauth" }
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
		options = { base_url = "https://gitlab.test" }
		local client = require("atlas.providers.gitlab.client")
		local err

		client.request("GET", "/user", nil, function(_, request_err)
			err = request_err
		end)

		assert.equal(0, #requests)
		assert.equal("Missing GitLab credentials in config", err)
	end)

	it("downloads upload images with the oauth bearer token", function()
		options = { base_url = "https://gitlab.test", auth_method = "oauth" }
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
