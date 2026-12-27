describe("core.http", function()
	local original_vim, original_module, original_preload
	local jobs, command_args, configs, decoded

	before_each(function()
		original_vim = vim
		original_module = package.loaded["atlas.core.http"]
		original_preload = package.preload["atlas.core.http"]
		package.loaded["atlas.core.http"] = nil
		package.preload["atlas.core.http"] = nil
		jobs, command_args, configs = {}, {}, {}
		decoded = { ["{}"] = {} }
		_G.vim = vim.tbl_extend("force", vim, {
			fn = {
				jobstart = function(args, opts)
					table.insert(command_args, args)
					table.insert(jobs, opts)
					return #jobs
				end,
				chansend = function(id, data)
					configs[id] = data
					return #data
				end,
				chanclose = function() end,
			},
			json = {
				decode = function(value)
					return assert(decoded[value], "Unexpected JSON: " .. value)
				end,
			},
		})
	end)

	after_each(function()
		_G.vim = original_vim
		package.loaded["atlas.core.http"] = original_module
		package.preload["atlas.core.http"] = original_preload
	end)

	it("runs at most ten requests at once and completes the queue", function()
		local handles = {}
		local completed = 0
		local http = require("atlas.core.http")
		for i = 1, 12 do
			local fetch = i % 2 == 0 and http.curl_text_request or http.curl_request
			handles[i] = fetch("GET", "https://example.test/" .. i, {}, nil, function(_, err, status)
				assert.is_nil(err)
				assert.equal(200, status)
				completed = completed + 1
			end)
		end

		assert.equal(10, #jobs)
		assert.equal(-1, handles[11].job_id)
		for i = 1, 12 do
			assert.equal(i, handles[i].job_id)
			jobs[i].on_stdout(i, { "__ATLAS_HTTP_CODE:200" })
			jobs[i].on_exit(i, 0)
			assert.equal(math.min(12, i + 10), #jobs)
		end
		assert.equal(12, completed)
	end)

	it("returns requested response headers", function()
		local http = require("atlas.core.http")
		local body = '{"value":[]}'
		local headers = '{"x-ms-continuationtoken":["next-page"]}'
		decoded[body] = { value = {} }
		decoded[headers] = { ["x-ms-continuationtoken"] = { "next-page" } }
		local result, err, status, response_headers
		http.curl_request("GET", "https://example.test/repositories", {}, nil, function(...)
			result, err, status, response_headers = ...
		end, { response_headers = true })

		assert.truthy(configs[1]:find("__ATLAS_HTTP_HEADERS:%{header_json}", 1, true))
		jobs[1].on_stdout(1, { body .. "__ATLAS_HTTP_CODE:200", "__ATLAS_HTTP_HEADERS:" .. headers })
		jobs[1].on_exit(1, 0)

		assert.same({ value = {} }, result)
		assert.is_nil(err)
		assert.equal(200, status)
		assert.same({ ["x-ms-continuationtoken"] = "next-page" }, response_headers)
	end)

	it("still succeeds when the response headers can't be read", function()
		local http = require("atlas.core.http")
		local result, err, status, response_headers
		http.curl_request("GET", "https://example.test/item", {}, nil, function(...)
			result, err, status, response_headers = ...
		end, { response_headers = true })
		jobs[1].on_stdout(1, { "{}__ATLAS_HTTP_CODE:200", "__ATLAS_HTTP_HEADERS:" })
		jobs[1].on_exit(1, 0)

		assert.same({}, result)
		assert.is_nil(err)
		assert.equal(200, status)
		assert.is_nil(response_headers)
	end)

	it("only sends headers to the original host when following redirects", function()
		local http = require("atlas.core.http")
		local result, err
		http.curl_text_request("GET", "https://git.test/a", { ["PRIVATE-TOKEN"] = "secret" }, nil, function(...)
			result, err = ...
		end)

		for id, url in ipairs({ "https://git.test/b", "https://storage.test/c", "http://git.test/d" }) do
			jobs[id].on_stdout(id, { "__ATLAS_HTTP_CODE:302 " .. url })
			jobs[id].on_exit(id, 0)
		end
		jobs[4].on_stdout(4, { "done__ATLAS_HTTP_CODE:200 " })
		jobs[4].on_exit(4, 0)

		assert.falsy(configs[1]:find("location", 1, true))
		assert.truthy(configs[1]:find("PRIVATE-TOKEN: secret", 1, true))
		assert.truthy(configs[2]:find("PRIVATE-TOKEN: secret", 1, true))
		assert.falsy(configs[3]:find("PRIVATE-TOKEN", 1, true))
		assert.truthy(configs[4]:find('url = "http://git.test/d"', 1, true))
		assert.falsy(configs[4]:find("PRIVATE-TOKEN", 1, true))
		assert.equal("done", result)
		assert.is_nil(err)
	end)
end)
