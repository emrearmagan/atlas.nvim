local M = {}

local METHOD_NOT_FOUND = -32601
local INTERNAL_ERROR = -32603
local REQUEST_CANCELLED = -32800

---@alias AtlasLspHandler fun(params: table, done: fun(err: lsp.ResponseError|nil, result: any)): { cancel: fun() }|nil

---@class AtlasLspServerOptions
---@field name string
---@field capabilities fun(): lsp.ServerCapabilities
---@field handlers table<string, AtlasLspHandler>

---@class AtlasLspPendingRequest
---@field respond fun(err: lsp.ResponseError|nil, result: any)
---@field handle { cancel: fun() }|nil

---@param opts AtlasLspServerOptions
---@return fun(dispatchers: vim.lsp.rpc.Dispatchers): vim.lsp.rpc.PublicClient
function M.create(opts)
	---@type table<string, AtlasLspHandler>
	local handlers = vim.tbl_extend("force", {
		initialize = function(_, done)
			done(nil, { capabilities = opts.capabilities(), serverInfo = { name = opts.name } })
		end,
		shutdown = function(_, done)
			done(nil, nil)
		end,
	}, opts.handlers)

	return function(dispatchers)
		local closing = false
		local next_id = 0
		---@type table<integer, AtlasLspPendingRequest>
		local pending = {}

		local function exit()
			if closing then
				return
			end
			closing = true
			for _, request in pairs(pending) do
				if request.handle then
					pcall(request.handle.cancel)
				end
			end
			pending = {}
			vim.schedule(function()
				dispatchers.on_exit(0, 0)
			end)
		end

		local rpc = {}

		function rpc.request(method, params, callback, notify_reply_callback)
			if closing then
				return false, nil
			end
			next_id = next_id + 1
			local id = next_id
			---@type AtlasLspPendingRequest
			local request = {}
			pending[id] = request

			function request.respond(err, result)
				if pending[id] ~= request then
					return
				end
				pending[id] = nil
				-- Older 0.11 releases leak requests that are answered before `request()` returns.
				vim.schedule(function()
					if notify_reply_callback then
						notify_reply_callback(id)
					end
					callback(err, result, id)
				end)
			end

			local handler = handlers[method]
			if not handler then
				request.respond({ code = METHOD_NOT_FOUND, message = "Method not found: " .. tostring(method) }, nil)
				return true, id
			end

			local ok, handle = pcall(handler, params or {}, request.respond)
			if not ok then
				request.respond({ code = INTERNAL_ERROR, message = tostring(handle) }, nil)
			elseif pending[id] == request then
				request.handle = handle
			end
			return true, id
		end

		function rpc.notify(method, params)
			if closing then
				return false
			end
			if method == "exit" then
				exit()
			elseif method == "$/cancelRequest" then
				local request = params and pending[params.id]
				if request then
					if request.handle then
						pcall(request.handle.cancel)
					end
					request.respond({ code = REQUEST_CANCELLED, message = "Request cancelled" }, nil)
				end
			end
			return true
		end

		function rpc.is_closing()
			return closing
		end

		rpc.terminate = exit

		return rpc
	end
end

return M
