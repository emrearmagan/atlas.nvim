describe("core.requests", function()
	local requests = require("atlas.core.requests")

	it("delivers a single-shot callback once", function()
		local scope = requests.new()
		local calls = 0
		scope.run(function(done)
			done("a")
			done("b")
		end, function(value)
			calls = calls + 1
			assert.are.equal("a", value)
		end)

		assert.equal(1, calls)
	end)

	it("delivers every callback in multi mode", function()
		local scope = requests.new()
		local values = {}
		scope.run(function(done)
			done("cached")
			done("network")
		end, function(value)
			table.insert(values, value)
		end, { multi = true })

		assert.are.same({ "cached", "network" }, values)
	end)

	it("stops multi deliveries after cancel", function()
		local scope = requests.new()
		local values = {}
		local deliver
		scope.run(function(done)
			deliver = done
		end, function(value)
			table.insert(values, value)
		end, { multi = true })

		deliver("first")
		scope.cancel()
		deliver("second")

		assert.are.same({ "first" }, values)
	end)

	it("ignores runs after cancel", function()
		local scope = requests.new()
		scope.cancel()
		local calls = 0
		local handle = scope.run(function(done)
			done("x")
		end, function()
			calls = calls + 1
		end)

		assert.is_nil(handle)
		assert.equal(0, calls)
	end)
end)
