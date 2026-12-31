local M = {}

local VERSIONS = { "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05" }

local INSTRUCTIONS = "Atlas connects the user's GitHub, GitLab, Bitbucket, Azure DevOps, Gitea, Forgejo, and Jira. "
	.. "Use the atlas_pulls and atlas_issues tools to find pull requests and issues, and to read one with its comments. "
	.. "atlas_pulls_comment adds review comments and suggestions to the user's pending review. "
	.. "Atlas notes are private review notes on a pull request or branch. "
	.. "They stay local and show up in the user's diff in Neovim, on a file or next to its lines. "
	.. "Use the atlas_notes tools to leave review findings as notes, or to read, resolve, or clean up the user's notes."

local tools = require("atlas.mcp.tools")

---@param id any
---@param result table|nil
---@param err table|nil
---@return string
local function reply(id, result, err)
	return vim.json.encode({ jsonrpc = "2.0", id = id, result = result, error = err })
end

---@param text string
---@return table
local function tool_error(text)
	return { content = { { type = "text", text = text } }, isError = true }
end

---@param name any
---@return AtlasMcpTool|nil
local function find_tool(name)
	for _, tool in ipairs(tools) do
		if tool.name == name then
			return tool
		end
	end
end

---@type table<string, fun(params: table): table>
local methods = {
	initialize = function(params)
		local version = params.protocolVersion
		return {
			protocolVersion = vim.tbl_contains(VERSIONS, version) and version or VERSIONS[1],
			capabilities = { tools = vim.empty_dict() },
			serverInfo = { name = "atlas", version = require("atlas.version") },
			instructions = INSTRUCTIONS,
		}
	end,
	ping = function()
		return vim.empty_dict()
	end,
	["tools/list"] = function()
		return {
			tools = vim.tbl_map(function(tool)
				return {
					name = tool.name,
					description = tool.description,
					inputSchema = tool.inputSchema,
					annotations = tool.annotations,
				}
			end, tools),
		}
	end,
}

---@param params table
---@param context AtlasMcpContext
---@param on_done fun(result: table|nil, err: table|nil)
local function call_tool(params, context, on_done)
	local tool = find_tool(params.name)
	if not tool then
		on_done(nil, { code = -32602, message = "Unknown tool: " .. tostring(params.name) })
		return
	end
	tool.call(params.arguments or {}, context, function(value, err)
		if value == nil then
			on_done(tool_error(tostring(err or "Tool failed")))
			return
		end
		on_done({ content = { { type = "text", text = vim.json.encode(value) } } })
	end)
end

---@param line string
---@param respond fun(response: string) Not called for notifications.
---@param context AtlasMcpContext
function M.handle(line, respond, context)
	local ok, message = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })
	if not ok or type(message) ~= "table" then
		respond(reply(vim.NIL, nil, { code = -32700, message = "Parse error" }))
		return
	end
	if message.id == nil or message.method == nil then
		return
	end
	local function send(result, err)
		respond(reply(message.id, result, err))
	end
	if message.method == "tools/call" then
		local called, err = pcall(call_tool, message.params or {}, context, send)
		if not called then
			send(tool_error(tostring(err)))
		end
		return
	end
	local method = methods[message.method]
	if not method then
		send(nil, { code = -32601, message = "Method not found: " .. tostring(message.method) })
		return
	end
	local called, result = pcall(method, message.params or {})
	if not called then
		send(nil, { code = -32603, message = tostring(result) })
		return
	end
	send(result)
end

-- Reads MCP messages from stdin until it closes. They go to the Neovim with Atlas set up when one runs.
---@param write fun(response: string)
function M.run(write)
	local remote = require("atlas.mcp.remote")
	local stdin = assert(vim.uv.new_pipe())
	stdin:open(0)
	local buffer, closed = "", false

	---@param line string
	local function dispatch(line)
		if vim.trim(line) == "" then
			return
		end
		local sent, err = remote.forward(line, write)
		if not sent then
			M.handle(line, write, { cwd = vim.fn.getcwd(), editor_error = err })
		end
	end

	stdin:read_start(vim.schedule_wrap(function(err, chunk)
		if err or not chunk then
			dispatch(buffer)
			closed = true
			return
		end
		local lines = vim.split(buffer .. chunk, "\n", { plain = true })
		buffer = table.remove(lines)
		for _, line in ipairs(lines) do
			dispatch(line)
		end
	end))

	while not closed do
		vim.wait(60000, function()
			return closed
		end)
	end
	stdin:close()
end

return M
