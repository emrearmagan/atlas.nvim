local M = {}

local MODULE = "atlas.providers.github.client"

---@param handlers { gh: function|nil, api: function|nil, get_cache: function|nil, set_cache: function|nil, hostname: function|nil } stubs for the client entry points
function M.install(handlers)
	handlers = handlers or {}
	package.loaded[MODULE] = nil
	package.preload[MODULE] = function()
		return {
			hostname = handlers.hostname or function()
				return "github.com"
			end,
			gh = handlers.gh or function() end,
			api = handlers.api or function() end,
			get_cache = handlers.get_cache or function() end,
			set_cache = handlers.set_cache or function() end,
			request_cached = handlers.request_cached or function(_, _, run_request, on_done, _opts)
				return run_request(function(value, err)
					on_done(value, err)
				end)
			end,
		}
	end
end

function M.uninstall()
	package.preload[MODULE] = nil
	package.loaded[MODULE] = nil
end

return M
