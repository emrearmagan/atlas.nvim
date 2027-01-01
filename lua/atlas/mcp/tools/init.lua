---@class AtlasMcpTool
---@field name string
---@field description string
---@field inputSchema table
---@field annotations table|nil
---@field call fun(args: table, context: AtlasMcpContext, on_done: fun(value: any, err: string|nil))

---@class AtlasMcpContext
---@field cwd string Directory of the agent.
---@field editor_error string|nil Why no Neovim with Atlas took the message.

---@type AtlasMcpTool[]
local tools = {}
for _, group in ipairs({
	require("atlas.mcp.tools.notes"),
	require("atlas.mcp.tools.pulls"),
	require("atlas.mcp.tools.issues"),
}) do
	vim.list_extend(tools, group)
end

return tools
