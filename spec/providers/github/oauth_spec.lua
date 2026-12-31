local config = require("atlas.config")
local core = require("atlas.core.oauth")

describe("github oauth", function()
	local options, system_calls, oauth_ensure

	before_each(function()
		options = { auth_method = "oauth", hostname = "ghe.test", oauth = { client_id = "client-123" } }
		system_calls = {}
		oauth_ensure = function(callback)
			callback("oauth-token")
		end

		stub(vim.fn, "executable", 1)
		stub(vim, "system", function(cmd, opts, on_exit)
			table.insert(system_calls, { cmd = cmd, opts = opts, on_exit = on_exit })
			return { pid = #system_calls, kill = function() end }
		end)

		stub(config, "provider_options", function(id)
			if id == "github" then
				return options
			end
			return nil
		end)
		stub(core, "login", function(_, _, callback)
			callback(nil, "Not Found")
		end)
		stub(core, "ensure", function(_, callback)
			return oauth_ensure(callback)
		end)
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
		vim.wait(0)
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
		vim.wait(0)

		assert.equal(0, #system_calls)
		assert.equal("Not signed in to github. Run :Atlas auth github", err)
	end)
end)
