local stub = require("luassert.stub")
local fs = require("spec.support.fs_stub")

describe("core.cache", function()
	local original_module, original_preload
	local time_stub, clock

	local function fresh()
		package.loaded["atlas.core.cache"] = nil
		return require("atlas.core.cache")
	end

	local function set_clock(value)
		clock = value
		time_stub.returns(clock)
	end

	before_each(function()
		original_module = package.loaded["atlas.core.cache"]
		original_preload = package.preload["atlas.core.cache"]
		time_stub = stub(os, "time")
		clock = 1700000000
		set_clock(clock)
		fs.install("/cache-stub")
	end)

	after_each(function()
		time_stub:revert()
		fs.uninstall()
		package.loaded["atlas.core.cache"] = original_module
		package.preload["atlas.core.cache"] = original_preload
	end)

	it("stores and reads an entry with its storage time", function()
		local cache = fresh()
		cache.set("provider:projects", { items = { "one", "two" } })

		local entry = cache.get("provider:projects")

		assert.are.same({ items = { "one", "two" } }, entry and entry.value)
		assert.is_number(entry and entry.stored_at)
		assert.is_nil(entry and entry.expires_at)
	end)

	it("serves an expired entry through get_stale and drops it through get", function()
		local cache = fresh()
		cache.set("provider:projects", { items = { "one" } }, 10)
		set_clock(clock + 11)

		local stale = cache.get_stale("provider:projects")
		assert.are.same({ items = { "one" } }, stale and stale.value)

		assert.is_nil(cache.get("provider:projects"))
		assert.is_nil(cache.get_stale("provider:projects"))
	end)

	it("returns nil for a missing key", function()
		local cache = fresh()

		assert.is_nil(cache.get("missing"))
		assert.is_nil(cache.get_stale("missing"))
	end)

	it("reads entries written by the old format without stored_at", function()
		local cache = fresh()
		local hash = vim.fn.sha256("legacy-key")
		local path = "/cache-stub/atlas/cache/" .. hash .. "__0.json"
		vim.fn.writefile({ '{"key":"legacy-key","value":{"v":1}}' }, path)

		local entry = cache.get("legacy-key")

		assert.are.same({ v = 1 }, entry and entry.value)
	end)

	it("clears only keys under the prefix", function()
		local cache = fresh()
		cache.set("github:issues", { a = 1 })
		cache.set("github:pr:42", { b = 2 })

		cache.clear_prefix("github:pr:")

		assert.is_nil(cache.get("github:pr:42"))
		assert.are.same({ a = 1 }, (cache.get("github:issues") or {}).value)
	end)

	it("clears every entry", function()
		local cache = fresh()
		cache.set("github:issues", { a = 1 })
		cache.set("jira:projects", { b = 2 })

		cache.clear_all()

		assert.is_nil(cache.get("github:issues"))
		assert.is_nil(cache.get("jira:projects"))
	end)
end)
