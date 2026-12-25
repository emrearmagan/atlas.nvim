local logger = require("atlas.core.logger")
local requests = require("atlas.core.requests")
local search = require("atlas.completion.search")

local M = {}

local MIN_SEARCH_LENGTH = 3

---@alias AtlasCompletionFetch fun(done: fun(items: AtlasCompletionItem[]|nil, err: string|nil)): { cancel: fun() }|nil

---@class AtlasCompletionReferences
---@field cache { get_cache: (fun(key: string): any), set_cache: fun(key: string, value: any) }
---@field key string
---@field recent AtlasCompletionFetch
---@field find (fun(query: string): AtlasCompletionFetch|nil)|nil

---@param cache { get_cache: (fun(key: string): any), set_cache: fun(key: string, value: any) }
---@param key string
---@param fetch AtlasCompletionFetch
---@param done fun(items: AtlasCompletionItem[]|nil, err: string|nil)
local function cached(cache, key, fetch, done)
	local items = cache.get_cache(key)
	if items ~= nil then
		done(items, nil)
		return nil
	end
	return fetch(function(result, err)
		if result then
			cache.set_cache(key, result)
		end
		done(result, err)
	end)
end

---@param found AtlasCompletionItem[]
---@param recent AtlasCompletionItem[]
---@return AtlasCompletionItem[]
local function merge(found, recent)
	local seen, items = {}, {}
	for _, list in ipairs({ found, recent }) do
		for _, item in ipairs(list) do
			if not seen[item.insert_text] then
				seen[item.insert_text] = true
				items[#items + 1] = item
			end
		end
	end
	return items
end

---@param opts AtlasCompletionReferences
---@param query string
---@param done fun(items: AtlasCompletionItem[]|nil, err: string|nil)
---@param request AtlasCompletionRequest|nil
---@return { cancel: fun() }|nil
function M.complete(opts, query, done, request)
	local function recent(callback)
		return cached(opts.cache, opts.key, opts.recent, callback)
	end
	local searchable = query:match("^%d+$") or #query >= MIN_SEARCH_LENGTH
	local fetch = searchable and opts.find and opts.find(query)
	if not fetch then
		return recent(done)
	end

	local function find(callback)
		return cached(opts.cache, opts.key .. ":" .. query:lower(), search.delayed(fetch, request), callback)
	end

	local scope = requests.new()
	scope.all({ recent = recent, found = find }, function(results, errors)
		if errors.recent then
			done(nil, errors.recent)
			return
		end
		if errors.found then
			logger.logwarn("Completion search failed", { key = opts.key, query = query, error = errors.found })
		end
		done(merge(results.found or {}, results.recent), nil)
	end)
	return scope
end

return M
