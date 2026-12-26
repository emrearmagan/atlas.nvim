local fs = require("spec.support.fs_stub")

describe("issues.providers.jira.api.fetch_issue swr", function()
	local stub = require("luassert.stub")

	local time_stub, issues_api, client, swr
	local requests, responses

	before_each(function()
		time_stub = stub(os, "time")
		time_stub.returns(1700000000)
		fs.install("/jira-details-stub")
		package.loaded["atlas.issues.providers.jira.api.issues"] = nil
		package.loaded["atlas.providers.jira.client"] = nil
		package.loaded["atlas.core.swr"] = nil
		package.loaded["atlas.core.cache"] = nil
		package.loaded["atlas.core.memory_cache"] = nil
		client = require("atlas.providers.jira.client")
		swr = require("atlas.core.swr")
		issues_api = require("atlas.issues.providers.jira.api.issues")
		requests = 0
		responses = {}
		client.request = function(_, _, _, callback)
			requests = requests + 1
			callback(responses[requests] or {}, nil)
			return { cancel = function() end }
		end
	end)

	after_each(function()
		time_stub:revert()
		client.clear_cache()
		swr.clear_inflight()
		fs.uninstall()
	end)

	local function fetch(callback, opts)
		return issues_api.fetch_issue({ key = "PROJ-1" }, opts, callback)
	end

	it("fetches once, then serves the fresh details from cache", function()
		responses = { { id = "1", key = "PROJ-1", fields = {} } }
		local first, second

		fetch(function(details, err)
			first = { details = details, err = err }
		end)
		fetch(function(details, err)
			second = { details = details, err = err }
		end)

		assert.equal(1, requests)
		assert.is_truthy(first and first.details)
		assert.are.same(first.details, second and second.details)
	end)

	it("skips the cache on force_refresh", function()
		responses = { { id = "1", key = "PROJ-1", fields = {} } }

		fetch(function() end)
		fetch(function() end, { force_refresh = true })

		assert.equal(2, requests)
	end)

	it("serves the stale details when the refresh fails", function()
		responses = { { id = "1", key = "PROJ-1", fields = { summary = "Title" } } }
		local calls = {}

		fetch(function(details, err)
			table.insert(calls, { details = details, err = err })
		end)

		-- Expire the copy, then fail the next fetch.
		time_stub.returns(1700000000 + 61)
		client.request = function(_, _, _, callback)
			requests = requests + 1
			callback(nil, "network down")
			return { cancel = function() end }
		end

		fetch(function(details, err)
			table.insert(calls, { details = details, err = err })
		end)

		assert.equal(2, requests)
		assert.is_truthy(calls[1] and calls[1].details)
		assert.is_nil(calls[1].err)
		-- Silent mode: the stale copy renders once, the failed refresh stays quiet.
		assert.are.same(calls[1].details, calls[2] and calls[2].details)
		assert.equal(2, #calls)
	end)
end)
