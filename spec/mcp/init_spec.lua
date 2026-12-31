local mcp = require("atlas.mcp")
local tools = require("atlas.mcp.tools")

---@param line string
---@return table|nil
local function send(line)
	local reply
	mcp.handle(line, function(response)
		reply = vim.json.decode(response)
	end, { cwd = "/repo" })
	return reply
end

---@param method string
---@param params table|nil
---@return table
local function request(method, params)
	return assert(send(vim.json.encode({ jsonrpc = "2.0", id = 1, method = method, params = params })))
end

describe("mcp", function()
	describe("initialize", function()
		it("keeps a protocol version it supports", function()
			local result = request("initialize", { protocolVersion = "2025-06-18" }).result
			assert.equal("2025-06-18", result.protocolVersion)
		end)

		it("offers its newest version for one it doesn't know", function()
			local result = request("initialize", { protocolVersion = "2099-01-01" }).result
			assert.equal("2025-11-25", result.protocolVersion)
		end)
	end)

	describe("tools/list", function()
		it("only requires properties the schema has", function()
			local missing = {}
			for _, tool in ipairs(request("tools/list").result.tools) do
				for _, name in ipairs(tool.inputSchema.required or {}) do
					if not tool.inputSchema.properties[name] then
						table.insert(missing, tool.name .. "." .. name)
					end
				end
			end
			assert.same({}, missing)
		end)
	end)

	describe("tools/call", function()
		local tool

		before_each(function()
			tool = {
				name = "atlas_test",
				description = "Test tool.",
				inputSchema = { type = "object" },
				call = function(_, _, on_done)
					on_done({})
				end,
			}
			table.insert(tools, tool)
		end)

		after_each(function()
			table.remove(tools)
		end)

		it("returns the tool's value as text", function()
			tool.call = function(args, context, on_done)
				on_done({ id = args.id, cwd = context.cwd })
			end
			local result = request("tools/call", { name = "atlas_test", arguments = { id = 7 } }).result
			assert.same({ id = 7, cwd = "/repo" }, vim.json.decode(result.content[1].text))
		end)

		it("returns a tool's error as a tool error", function()
			tool.call = function(_, _, on_done)
				on_done(nil, "No provider is configured")
			end
			local result = request("tools/call", { name = "atlas_test" }).result
			assert.same({ content = { { type = "text", text = "No provider is configured" } }, isError = true }, result)
		end)

		it("returns a tool that throws as a tool error", function()
			tool.call = function()
				error("boom", 0)
			end
			local result = request("tools/call", { name = "atlas_test" }).result
			assert.same({ content = { { type = "text", text = "boom" } }, isError = true }, result)
		end)

		it("rejects an unknown tool", function()
			assert.equal(-32602, request("tools/call", { name = "atlas_missing" }).error.code)
		end)
	end)

	it("doesn't answer notifications", function()
		assert.is_nil(send(vim.json.encode({ jsonrpc = "2.0", method = "notifications/initialized" })))
	end)

	it("rejects unknown methods", function()
		assert.equal(-32601, request("resources/list").error.code)
	end)

	it("answers a message it can't read with a parse error", function()
		assert.equal(-32700, assert(send("{")).error.code)
	end)
end)
