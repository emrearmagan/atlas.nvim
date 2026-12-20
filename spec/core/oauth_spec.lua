describe("core.oauth", function()
	local original_vim, original_modules
	local requests, timers, files, chmods

	local source = {
		id = "github",
		host = "github.test",
		client_id = "client-123",
		scopes = { "repo", "read:org" },
		device_url = "https://github.test/login/device/code",
		token_url = "https://github.test/login/oauth/access_token",
	}

	local token_path = "/data/atlas-oauth/github-github.test.json"

	local function install_http()
		package.loaded["atlas.core.http"] = {
			curl_request = function(method, url, headers, data, callback)
				local request = {
					method = method,
					url = url,
					headers = headers,
					data = data,
					callback = callback,
					cancelled = false,
				}
				table.insert(requests, request)
				return {
					job_id = #requests,
					cancel = function()
						request.cancelled = true
					end,
				}
			end,
		}
	end

	before_each(function()
		original_vim = vim
		original_modules = {}
		for _, name in ipairs({
			"atlas.core.oauth",
			"atlas.core.http",
			"atlas.core.logger",
			"atlas.core.storage",
		}) do
			original_modules[name] = { loaded = package.loaded[name], preload = package.preload[name] }
			package.loaded[name] = nil
			package.preload[name] = nil
		end

		requests, timers, files, chmods = {}, {}, {}, {}
		_G.vim = vim.tbl_extend("force", vim, {
			defer_fn = function(fn, ms)
				table.insert(timers, { fn = fn, ms = ms })
				return {
					stop = function() end,
					close = function() end,
				}
			end,
			uv = {
				fs_chmod = function(path, mode)
					table.insert(chmods, { path = path, mode = mode })
				end,
			},
			fn = vim.tbl_extend("force", vim.fn, {
				mkdir = function()
					return 1
				end,
				filereadable = function(path)
					return files[path] ~= nil and 1 or 0
				end,
				delete = function(path)
					files[path] = nil
					return 0
				end,
			}),
		})

		package.loaded["atlas.core.logger"] = {
			loginfo = function() end,
			logwarn = function() end,
			logerror = function() end,
		}
		package.loaded["atlas.core.storage"] = {
			root = function()
				return "/data/atlas"
			end,
			read = function(path)
				return files[path], nil
			end,
			write = function(path, value)
				files[path] = value
				return nil
			end,
		}
		install_http()
	end)

	after_each(function()
		_G.vim = original_vim
		for name, saved in pairs(original_modules) do
			package.loaded[name] = saved.loaded
			package.preload[name] = saved.preload
		end
	end)

	it("runs the device flow and stores the token with owner-only permissions", function()
		local oauth = require("atlas.core.oauth")
		local code
		local token, err

		oauth.login(source, {
			on_code = function(user_code, uri, complete)
				code = { user_code = user_code, uri = uri, complete = complete }
			end,
		}, function(result, login_err)
			token, err = result, login_err
		end)

		assert.equal(1, #requests)
		assert.equal(source.device_url, requests[1].url)
		assert.equal("POST", requests[1].method)
		assert.truthy(requests[1].data:find("client_id=client%-123"))
		assert.truthy(requests[1].data:find("scope=repo%%20read%%3Aorg"))

		requests[1].callback({
			device_code = "device-1",
			user_code = "ABCD-EFGH",
			verification_uri = "https://github.test/login/device",
			expires_in = 900,
			interval = 5,
		}, nil, 200)

		assert.same({ user_code = "ABCD-EFGH", uri = "https://github.test/login/device" }, {
			user_code = code.user_code,
			uri = code.uri,
		})
		assert.equal(5, timers[1].ms / 1000)

		timers[1].fn()
		assert.equal(2, #requests)
		assert.truthy(requests[2].data:find("grant_type=urn%%3Aietf%%3Aparams%%3Aoauth%%3Agrant%-type%%3Adevice_code"))

		requests[2].callback({ error = "authorization_pending" }, "HTTP 400: authorization_pending", 400)
		assert.equal(2, #timers)

		timers[2].fn()
		assert.equal(3, #requests)
		requests[3].callback({
			access_token = "access-1",
			refresh_token = "refresh-1",
			token_type = "bearer",
			scope = "repo",
			expires_in = 3600,
		}, nil, 200)

		assert.is_nil(err)
		assert.equal("access-1", token.access_token)
		assert.equal("refresh-1", token.refresh_token)
		assert.equal("client-123", token.client_id)
		assert.truthy(token.expires_at > os.time())

		local stored = files[token_path]
		assert.equal("access-1", stored.access_token)
		assert.equal("refresh-1", stored.refresh_token)
		assert.equal(384, chmods[1].mode)
	end)

	it("waits longer after slow_down", function()
		local oauth = require("atlas.core.oauth")
		oauth.login(source, {}, function() end)
		requests[1].callback({
			device_code = "device-1",
			user_code = "ABCD",
			verification_uri = "https://github.test/login/device",
			expires_in = 900,
			interval = 5,
		}, nil, 200)

		timers[1].fn()
		requests[2].callback({ error = "slow_down" }, "HTTP 400: slow_down", 400)
		assert.equal(10, timers[2].ms / 1000)
	end)

	it("stops polling when the login is cancelled", function()
		local oauth = require("atlas.core.oauth")
		local called = false
		local handle = oauth.login(source, {}, function()
			called = true
		end)

		requests[1].callback({
			device_code = "device-1",
			user_code = "ABCD",
			verification_uri = "https://github.test/login/device",
			expires_in = 900,
			interval = 5,
		}, nil, 200)

		handle.cancel()
		timers[1].fn()

		assert.equal(1, #requests)
		assert.is_false(called)
	end)

	it("reports an expired device code", function()
		local oauth = require("atlas.core.oauth")
		local err
		oauth.login(source, {}, function(_, login_err)
			err = login_err
		end)

		requests[1].callback({
			device_code = "device-1",
			user_code = "ABCD",
			verification_uri = "https://github.test/login/device",
			expires_in = -1,
			interval = 5,
		}, nil, 200)

		timers[1].fn()
		assert.equal("OAuth device code expired", err)
	end)

	it("returns a stored token without a request", function()
		local oauth = require("atlas.core.oauth")
		files[token_path] = {
			access_token = "cached",
			client_id = "client-123",
			expires_at = os.time() + 3600,
		}

		local token
		oauth.ensure(source, function(value)
			token = value
		end)

		assert.equal("cached", token)
		assert.equal(0, #requests)
	end)

	it("refreshes an expired token once for concurrent callers", function()
		local oauth = require("atlas.core.oauth")
		files[token_path] = {
			access_token = "old",
			refresh_token = "refresh-1",
			client_id = "client-123",
			expires_at = os.time() - 10,
		}

		local tokens = {}
		oauth.ensure(source, function(value)
			tokens[1] = value
		end)
		oauth.ensure(source, function(value)
			tokens[2] = value
		end)

		assert.equal(1, #requests)
		requests[1].callback({
			access_token = "new",
			refresh_token = "refresh-2",
			expires_in = 3600,
		}, nil, 200)

		assert.same({ "new", "new" }, tokens)
		assert.equal("new", files[token_path].access_token)
		assert.equal("refresh-2", files[token_path].refresh_token)
	end)

	it("clears a rejected refresh token and asks for a new login", function()
		local oauth = require("atlas.core.oauth")
		files[token_path] = {
			access_token = "old",
			refresh_token = "refresh-1",
			client_id = "client-123",
			expires_at = os.time() - 10,
		}

		local err
		oauth.ensure(source, function(_, value)
			err = value
		end)
		requests[1].callback({ error = "bad_refresh_token" }, "HTTP 400: bad_refresh_token", 400)

		assert.equal("OAuth session expired. Run :Atlas auth github", err)
		assert.is_nil(files[token_path])
	end)

	it("keeps a shared refresh alive when one caller cancels", function()
		local oauth = require("atlas.core.oauth")
		files[token_path] = {
			access_token = "old",
			refresh_token = "refresh-1",
			client_id = "client-123",
			expires_at = os.time() - 10,
		}

		local first, second
		local handle = oauth.ensure(source, function(value)
			first = value
		end)
		oauth.ensure(source, function(value)
			second = value
		end)

		handle.cancel()
		requests[1].callback({ access_token = "new", expires_in = 3600 }, nil, 200)

		assert.is_nil(first)
		assert.equal("new", second)
	end)

	it("cancels the refresh when every caller cancels", function()
		local oauth = require("atlas.core.oauth")
		files[token_path] = {
			access_token = "old",
			refresh_token = "refresh-1",
			client_id = "client-123",
			expires_at = os.time() - 10,
		}

		local first = oauth.ensure(source, function() end)
		local second = oauth.ensure(source, function() end)
		first.cancel()
		assert.is_false(requests[1].cancelled)
		second.cancel()
		assert.is_true(requests[1].cancelled)
	end)

	it("reports an expired token that cannot be refreshed", function()
		local oauth = require("atlas.core.oauth")
		files[token_path] = {
			access_token = "old",
			client_id = "client-123",
			expires_at = os.time() - 10,
		}

		local err
		oauth.ensure(source, function(_, value)
			err = value
		end)

		assert.equal("OAuth session expired. Run :Atlas auth github", err)
	end)
end)
