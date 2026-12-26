local stub = require("luassert.stub")

describe("core.swr", function()
	local original_cache_preload, original_memory_preload
	local original_cache_loaded, original_memory_loaded
	local time_stub, clock, disk, memory, fetch_count

	local function make_store()
		local store = {}
		local s = {}

		function s.get(key)
			local entry = store[key]
			if not entry then
				return nil
			end
			if entry.expires_at and clock > entry.expires_at then
				store[key] = nil
				return nil
			end
			return entry
		end

		function s.get_stale(key)
			return store[key]
		end

		function s.set(key, value, ttl)
			local expires_at = nil
			if ttl and ttl > 0 then
				expires_at = clock + ttl
			end
			store[key] = { value = value, expires_at = expires_at }
		end

		return s
	end

	local function fresh()
		return require("atlas.core.swr")
	end

	local function advance(seconds)
		clock = clock + seconds
		time_stub.returns(clock)
	end

	-- A fetch stand-in. The test resolves it through gate.resolve.
	local function gate()
		local pending_done
		fetch_count = 0
		return {
			fetch = function(done)
				fetch_count = fetch_count + 1
				pending_done = done
				return { cancel = function() end }
			end,
			resolve = function(value, err)
				pending_done(value, err)
			end,
			count = function()
				return fetch_count
			end,
		}
	end

	-- Collects on_data and on_error calls for assertions.
	local function collector()
		local calls = {}
		return {
			calls = calls,
			on_data = function(value, source)
				table.insert(calls, { value = value, source = source })
			end,
			on_error = function(err)
				table.insert(calls, { error = err })
			end,
		}
	end

	before_each(function()
		original_cache_preload = package.preload["atlas.core.cache"]
		original_memory_preload = package.preload["atlas.core.memory_cache"]
		original_cache_loaded = package.loaded["atlas.core.cache"]
		original_memory_loaded = package.loaded["atlas.core.memory_cache"]
		time_stub = stub(os, "time")
		clock = 1700000000
		time_stub.returns(clock)
		disk, memory = make_store(), make_store()
		package.preload["atlas.core.cache"] = function()
			return disk
		end
		package.preload["atlas.core.memory_cache"] = function()
			return memory
		end
		package.loaded["atlas.core.cache"] = nil
		package.loaded["atlas.core.memory_cache"] = nil
		package.loaded["atlas.core.swr"] = nil
	end)

	after_each(function()
		time_stub:revert()
		package.preload["atlas.core.cache"] = original_cache_preload
		package.preload["atlas.core.memory_cache"] = original_memory_preload
		package.loaded["atlas.core.cache"] = original_cache_loaded
		package.loaded["atlas.core.memory_cache"] = original_memory_loaded
		package.loaded["atlas.core.swr"] = nil
	end)

	it("serves a fresh memory copy without fetching", function()
		local swr = fresh()
		memory.set("k", "v", 100)
		local calls = collector()
		local request = gate()

		swr.fetch("k", { ttl = 100, fetch = request.fetch, on_data = calls.on_data, on_error = calls.on_error })

		assert.are.same({ { value = "v", source = "cache" } }, calls.calls)
		assert.equal(0, request.count())
	end)

	it("serves a fresh disk copy and backfills memory", function()
		local swr = fresh()
		disk.set("k", "v", 100)
		local calls = collector()
		local request = gate()

		swr.fetch("k", { ttl = 100, fetch = request.fetch, on_data = calls.on_data, on_error = calls.on_error })

		assert.are.same({ { value = "v", source = "cache" } }, calls.calls)
		assert.are.equal("v", (memory.get("k") or {}).value)
	end)

	it("fetches, stores, and delivers on a miss", function()
		local swr = fresh()
		local calls = collector()
		local request = gate()

		swr.fetch("k", { ttl = 100, fetch = request.fetch, on_data = calls.on_data, on_error = calls.on_error })
		assert.equal(1, request.count())

		request.resolve("fresh", nil)

		assert.are.same({ { value = "fresh", source = "network" } }, calls.calls)
		assert.are.equal("fresh", (memory.get("k") or {}).value)
		assert.are.equal("fresh", (disk.get("k") or {}).value)
	end)

	it("renders stale at once, then revalidates", function()
		local swr = fresh()
		disk.set("k", "old", 10)
		advance(11)
		local calls = collector()
		local request = gate()

		swr.fetch("k", { ttl = 100, fetch = request.fetch, on_data = calls.on_data, on_error = calls.on_error })
		request.resolve("new", nil)

		assert.are.same({
			{ value = "old", source = "cache" },
			{ value = "new", source = "network" },
		}, calls.calls)
	end)

	it("stays silent when the revalidation of a shown stale copy fails", function()
		local swr = fresh()
		disk.set("k", "old", 10)
		advance(11)
		local calls = collector()
		local request = gate()

		swr.fetch("k", { ttl = 100, fetch = request.fetch, on_data = calls.on_data, on_error = calls.on_error })
		request.resolve(nil, "boom")

		assert.are.same({ { value = "old", source = "cache" } }, calls.calls)
	end)

	it("serves a stale copy when a forced refresh fails", function()
		local swr = fresh()
		disk.set("k", "old", 10)
		advance(11)
		local calls = collector()
		local request = gate()

		swr.fetch("k", {
			ttl = 100,
			fetch = request.fetch,
			on_data = calls.on_data,
			on_error = calls.on_error,
			force_refresh = true,
		})
		request.resolve(nil, "boom")

		assert.are.same({ { value = "old", source = "stale" } }, calls.calls)
	end)

	it("reports the error when nothing is cached", function()
		local swr = fresh()
		local calls = collector()
		local request = gate()

		swr.fetch("k", { ttl = 100, fetch = request.fetch, on_data = calls.on_data, on_error = calls.on_error })
		request.resolve(nil, "boom")

		assert.are.same({ { error = "boom" } }, calls.calls)
	end)

	it("coalesces concurrent fetches for one key", function()
		local swr = fresh()
		local first, second = collector(), collector()
		local request = gate()

		swr.fetch("k", { ttl = 100, fetch = request.fetch, on_data = first.on_data, on_error = first.on_error })
		swr.fetch("k", { ttl = 100, fetch = request.fetch, on_data = second.on_data, on_error = second.on_error })

		assert.equal(1, request.count())

		request.resolve("x", nil)

		assert.are.same({ { value = "x", source = "network" } }, first.calls)
		assert.are.same({ { value = "x", source = "network" } }, second.calls)
	end)

	it("fetches without caching when ttl is zero", function()
		local swr = fresh()
		disk.set("k", "v", 100)
		local calls = collector()
		local request = gate()

		swr.fetch("k", { ttl = 0, fetch = request.fetch, on_data = calls.on_data, on_error = calls.on_error })
		request.resolve("fresh", nil)

		assert.are.same({ { value = "fresh", source = "network" } }, calls.calls)
		assert.are.equal("v", (disk.get("k") or {}).value)
		assert.is_nil(memory.get("k"))
	end)

	it("delivers at most once in silent mode and still refreshes the store", function()
		local swr = fresh()
		disk.set("k", "old", 10)
		advance(11)
		local calls = collector()
		local request = gate()

		swr.fetch("k", {
			ttl = 100,
			fetch = request.fetch,
			on_data = calls.on_data,
			on_error = calls.on_error,
			silent_updates = true,
		})
		request.resolve("new", nil)

		assert.are.same({ { value = "old", source = "cache" } }, calls.calls)
		assert.are.equal("new", (memory.get("k") or {}).value)
		assert.are.equal("new", (disk.get("k") or {}).value)
	end)

	it("delivers the network result once in silent mode on a miss", function()
		local swr = fresh()
		local calls = collector()
		local request = gate()

		swr.fetch("k", {
			ttl = 100,
			fetch = request.fetch,
			on_data = calls.on_data,
			on_error = calls.on_error,
			silent_updates = true,
		})
		request.resolve("x", nil)

		assert.are.same({ { value = "x", source = "network" } }, calls.calls)
	end)

	it("skips a fresh cache read when force_refresh is set", function()
		local swr = fresh()
		disk.set("k", "v", 100)
		local calls = collector()
		local request = gate()

		swr.fetch("k", {
			ttl = 100,
			fetch = request.fetch,
			on_data = calls.on_data,
			on_error = calls.on_error,
			force_refresh = true,
		})
		request.resolve("new", nil)

		assert.equal(1, request.count())
		assert.are.same({ { value = "new", source = "network" } }, calls.calls)
	end)

	it("cancel removes the caller and clears the in-flight call", function()
		local swr = fresh()
		local calls = collector()
		local request = gate()

		local handle =
			swr.fetch("k", { ttl = 100, fetch = request.fetch, on_data = calls.on_data, on_error = calls.on_error })
		handle.cancel()
		request.resolve(nil, "boom")
		assert.equal(0, #calls.calls)

		local later = collector()
		swr.fetch("k", { ttl = 100, fetch = request.fetch, on_data = later.on_data, on_error = later.on_error })
		assert.equal(2, request.count())

		request.resolve("y", nil)
		assert.are.same({ { value = "y", source = "network" } }, later.calls)
	end)
end)
