describe("github oauth", function()
	local original_vim, original_modules
	local options, system_calls, oauth_ensure

	local function save_module(name)
		original_modules[name] = { loaded = package.loaded[name], preload = package.preload[name] }
		package.loaded[name] = nil
		package.preload[name] = nil
	end

	before_each(function()
		original_vim = vim
		original_modules = {}
		for _, name in ipairs({
			"atlas.providers.github.oauth",
			"atlas.providers.github.client",
			"atlas.config",
			"atlas.core.oauth",
			"atlas.core.logger",
		}) do
			save_module(name)
		end

		options = { auth_method = "oauth", hostname = "ghe.test", oauth = { client_id = "client-123" } }
		system_calls = {}
		oauth_ensure = function(callback)
			callback("oauth-token")
		end

		_G.vim = vim.tbl_extend("force", vim, {
			tbl_contains = function(list, value)
				for _, item in ipairs(list) do
					if item == value then
						return true
					end
				end
				return false
			end,
			json = {
				encode = vim.json and vim.json.encode or function() end,
				decode = function()
					return { login = "demo" }
				end,
			},
			fn = vim.tbl_extend("force", vim.fn, {
				executable = function()
					return 1
				end,
			}),
			system = function(cmd, opts, on_exit)
				table.insert(system_calls, { cmd = cmd, opts = opts, on_exit = on_exit })
				return { pid = #system_calls, kill = function() end }
			end,
		})

		package.loaded["atlas.config"] = {
			provider_options = function(id)
				if id == "github" then
					return options
				end
				return nil
			end,
		}
		package.loaded["atlas.core.logger"] = {
			loginfo = function() end,
			logwarn = function() end,
			logerror = function() end,
		}
		package.loaded["atlas.core.oauth"] = {
			login = function(_, _, callback)
				callback(nil, "Not Found")
			end,
			ensure = function(_, callback)
				return oauth_ensure(callback)
			end,
			load = function() end,
			clear = function() end,
		}
	end)

	after_each(function()
		_G.vim = original_vim
		for name, saved in pairs(original_modules) do
			package.loaded[name] = saved.loaded
			package.preload[name] = saved.preload
		end
	end)

	it("builds endpoints from the configured host", function()
		local oauth = require("atlas.providers.github.oauth")
		local source, err = oauth.source()

		assert.is_nil(err)
		assert.equal("github", source.id)
		assert.equal("ghe.test", source.host)
		assert.equal("client-123", source.client_id)
		assert.same({ "repo", "read:org", "gist" }, source.scopes)
		assert.equal("https://ghe.test/login/device/code", source.device_url)
		assert.equal("https://ghe.test/login/oauth/access_token", source.token_url)
	end)

	it("accepts scopes as a space separated string", function()
		options.oauth.scopes = "repo read:user"
		local oauth = require("atlas.providers.github.oauth")
		local source = assert(oauth.source())
		assert.same({ "repo", "read:user" }, source.scopes)
	end)

	it("reports missing oauth configuration", function()
		options = { oauth = { client_id = "client-123" } }
		local oauth = require("atlas.providers.github.oauth")
		local source, err = oauth.source()

		assert.is_nil(source)
		assert.equal('providers.github.auth_method is not "oauth"', err)
	end)

	it("explains a rejected oauth app", function()
		local oauth = require("atlas.providers.github.oauth")
		local err

		oauth.login({}, function(_, login_err)
			err = login_err
		end)

		assert.equal(
			"GitHub rejected the OAuth app. Check providers.github.oauth.client_id and enable Device flow for the app.",
			err
		)
	end)

	it("passes the oauth token to gh through GH_ENTERPRISE_TOKEN on GHES", function()
		local client = require("atlas.providers.github.client")
		local result, err

		client.gh({ "api", "user" }, function(value, request_err)
			result, err = value, request_err
		end)

		assert.equal(1, #system_calls)
		assert.equal("oauth-token", system_calls[1].opts.env.GH_ENTERPRISE_TOKEN)
		assert.is_nil(system_calls[1].opts.env.GH_TOKEN)
		assert.equal("ghe.test", system_calls[1].opts.env.GH_HOST)

		system_calls[1].on_exit({ code = 0, stdout = '{"login":"demo"}' })
		assert.same({ login = "demo" }, result)
		assert.is_nil(err)
	end)

	it("passes the oauth token to gh through GH_TOKEN on github.com", function()
		options.hostname = "github.com"
		local client = require("atlas.providers.github.client")

		client.gh({ "api", "user" }, function() end)

		assert.equal(1, #system_calls)
		assert.equal("oauth-token", system_calls[1].opts.env.GH_TOKEN)
		assert.is_nil(system_calls[1].opts.env.GH_ENTERPRISE_TOKEN)
	end)

	it("reports an oauth error without starting gh", function()
		oauth_ensure = function(callback)
			callback(nil, "Not signed in to github. Run :Atlas auth github")
		end
		local client = require("atlas.providers.github.client")
		local err

		client.gh({ "api", "user" }, function(_, request_err)
			err = request_err
		end)

		assert.equal(0, #system_calls)
		assert.equal("Not signed in to github. Run :Atlas auth github", err)
	end)
end)
