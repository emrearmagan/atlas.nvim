local requests = require("atlas.core.requests")

local M = {}

M.DELAY_MS = 200

---@class AtlasCompletionUserList
---@field items AtlasCompletionItem[]
---@field complete boolean

---@alias AtlasCompletionUserFetch fun(done: fun(list: AtlasCompletionUserList|nil, err: string|nil)): { cancel: fun() }|nil

---@class AtlasCompletionUserSearch
---@field cache { get_cache: (fun(key: string): any), set_cache: fun(key: string, value: any) }
---@field key string
---@field fetch fun(query: string): AtlasCompletionUserFetch

---@param fetch fun(done: fun(result: any, err: string|nil)): { cancel: fun() }|nil
---@param request AtlasCompletionRequest|nil
---@return fun(done: fun(result: any, err: string|nil)): { cancel: fun() }
function M.delayed(fetch, request)
	return function(done)
		return requests.delay(M.DELAY_MS, function(callback)
			-- Engines like blink.cmp queue keystrokes behind a running request instead of cancelling it.
			if request and request.stale() then
				callback(nil, nil)
				return nil
			end
			return fetch(callback)
		end, done)
	end
end

---@param opts AtlasCompletionUserSearch
---@param query string
---@param done fun(items: AtlasCompletionItem[]|nil, err: string|nil)
---@param request AtlasCompletionRequest|nil
---@return { cancel: fun() }|nil
function M.users(opts, query, done, request)
	local needle = query:lower()
	local fallback
	for length = #needle, 0, -1 do
		local list = opts.cache.get_cache(opts.key .. ":" .. needle:sub(1, length))
		if list then
			-- A list without truncated results already holds every match for a longer query.
			if length == #needle or list.complete then
				done(list.items, nil)
				return nil
			end
			fallback = fallback or list.items
		end
	end

	local function fetch(callback)
		return opts.fetch(query)(function(list, err)
			if list then
				opts.cache.set_cache(opts.key .. ":" .. needle, list)
			end
			callback(list, err)
		end)
	end
	local function finish(list, err)
		if err then
			done(nil, err)
			return
		end
		done(list and list.items or fallback or {}, nil)
	end
	if query == "" then
		return fetch(finish)
	end
	return M.delayed(fetch, request)(finish)
end

return M
