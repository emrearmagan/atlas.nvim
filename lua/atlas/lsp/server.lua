local M = {}

local ErrorCodes = vim.lsp.protocol.ErrorCodes
local Methods = vim.lsp.protocol.Methods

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
		[Methods.initialize] = function(_, done)
			done(nil, { capabilities = opts.capabilities(), serverInfo = { name = opts.name } })
		end,
		[Methods.shutdown] = function(_, done)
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
				-- Neovim before 0.11.2 breaks on responses sent before rpc.request() returns (neovim/neovim#33624).
				vim.schedule(function()
					if notify_reply_callback then
						notify_reply_callback(id)
					end
					callback(err, result, id)
				end)
			end

			local handler = handlers[method]
			if not handler then
				request.respond(
					{ code = ErrorCodes.MethodNotFound, message = "Method not found: " .. tostring(method) },
					nil
				)
				return true, id
			end

			local ok, handle = pcall(handler, params or {}, request.respond)
			if not ok then
				request.respond({ code = ErrorCodes.InternalError, message = tostring(handle) }, nil)
			elseif pending[id] == request then
				request.handle = handle
			end
			return true, id
		end

		function rpc.notify(method, params)
			if closing then
				return false
			end
			if method == Methods.exit then
				exit()
			elseif method == Methods.dollar_cancelRequest then
				local request = params and pending[params.id]
				if request then
					if request.handle then
						pcall(request.handle.cancel)
					end
					request.respond({ code = ErrorCodes.RequestCancelled, message = "Request cancelled" }, nil)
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
