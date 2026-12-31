local fs = require("spec.support.fs_stub")

describe("providers.jira.client request_cached", function()
	local stub = require("luassert.stub")

	local time_stub, client, memory_cache, swr

	before_each(function()
		time_stub = stub(os, "time")
		time_stub.returns(1700000000)
		fs.install("/jira-cache-stub")
		package.loaded["atlas.providers.jira.client"] = nil
		package.loaded["atlas.core.swr"] = nil
		package.loaded["atlas.core.cache"] = nil
		package.loaded["atlas.core.memory_cache"] = nil
		client = require("atlas.providers.jira.client")
		memory_cache = require("atlas.core.memory_cache")
		swr = require("atlas.core.swr")
	end)

	after_each(function()
		time_stub:revert()
		client.clear_cache()
		memory_cache.clear_all()
		swr.clear_inflight()
		fs.uninstall()
	end)

	local function collect()
		local calls = {}
		return {
			calls = calls,
			on_done = function(value, err)
				table.insert(calls, { value = value, err = err })
			end,
		}
	end

	it("serves a fresh copy from cache without a request", function()
		client.set_cache("projects:list", { items = { "a" } }, 100)
		local calls = collect()
		local requested = false

		client.request_cached("projects:list", 100, function(done)
			requested = true
			done(nil, "should not run")
		end, calls.on_done)

		assert.is_false(requested)
		assert.are.same({ { value = { items = { "a" } }, err = nil } }, calls.calls)
	end)

	it("fetches on a miss, stores the copy, and serves it next time", function()
		local calls = collect()
		local requested = 0
		local function run(done)
			requested = requested + 1
			done({ items = { "b" } }, nil)
		end

		client.request_cached("projects:list", 100, run, calls.on_done)

		assert.equal(1, requested)
		assert.are.same({ { value = { items = { "b" } }, err = nil } }, calls.calls)

		calls = collect()
		client.request_cached("projects:list", 100, run, calls.on_done)

		assert.equal(1, requested)
		assert.are.same({ { value = { items = { "b" } }, err = nil } }, calls.calls)
	end)

	it("serves a persistent copy when memory is empty", function()
		client.set_persistent_cache("projects:list", { items = { "c" } }, 100)
		memory_cache.clear_all()
		local calls = collect()

		client.request_cached("projects:list", 100, function(done)
			done(nil, "should not run")
		end, calls.on_done)

		assert.are.same({ { value = { items = { "c" } }, err = nil } }, calls.calls)
	end)

	it("prefixes keys with the provider name", function()
		client.set_cache("prefix-check", "v", 100)
		local entry = memory_cache.get("jira:prefix-check")
		assert.are.equal("v", entry and entry.value)
	end)
end)
