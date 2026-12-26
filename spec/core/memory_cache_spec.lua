local stub = require("luassert.stub")

describe("core.memory_cache", function()
	local time_stub, clock

	local function set_clock(value)
		clock = value
		time_stub.returns(clock)
	end

	local function fresh()
		package.loaded["atlas.core.memory_cache"] = nil
		return require("atlas.core.memory_cache")
	end

	before_each(function()
		time_stub = stub(os, "time")
		clock = 1700000000
		set_clock(clock)
		package.loaded["atlas.core.memory_cache"] = nil
	end)

	after_each(function()
		time_stub:revert()
	end)

	it("stores and reads a value with its storage time", function()
		local cache = fresh()
		cache.set("key", { a = 1 })

		local entry = cache.get("key")

		assert.are.same({ a = 1 }, entry and entry.value)
		assert.is_number(entry and entry.stored_at)
	end)

	it("evicts the oldest entry beyond 200 items", function()
		local cache = fresh()
		for index = 1, 201 do
			cache.set("key-" .. index, index)
		end

		assert.is_nil(cache.get("key-1"))
		assert.are.equal(201, (cache.get("key-201") or {}).value)
	end)

	it("expires entries after the ttl and serves them through get_stale", function()
		local cache = fresh()
		cache.set("key", "value", 10)
		set_clock(clock + 11)

		local stale = cache.get_stale("key")
		assert.are.equal("value", stale and stale.value)

		assert.is_nil(cache.get("key"))
	end)

	it("clears by prefix and fully", function()
		local cache = fresh()
		cache.set("github:issues", 1)
		cache.set("github:pr:42", 2)

		cache.clear_prefix("github:pr:")
		assert.is_nil(cache.get("github:pr:42"))
		assert.are.equal(1, (cache.get("github:issues") or {}).value)

		cache.clear_all()
		assert.is_nil(cache.get("github:projects"))
	end)
end)
