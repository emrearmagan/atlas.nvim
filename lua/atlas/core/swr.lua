---Stale-while-revalidate fetch helper.
---Serves a cached copy at once. Refreshes silently in the background when
---the copy is stale, and serves a stale copy when the refresh fails.

local M = {}

local cache = require("atlas.core.cache")
local memory_cache = require("atlas.core.memory_cache")

---@alias SwrSource "cache"|"network"|"stale"

---@class SwrOptions
---@field ttl number|nil Seconds a stored copy stays fresh. Zero or less disables caching.
---@field fetch fun(done: fun(value: any|nil, err: string|nil)): { cancel: fun() }|nil Starts one request.
---@field on_data fun(value: any, source: SwrSource) May fire once with "cache", then again with "network" or "stale".
---@field on_error fun(err: string) Fires when the fetch fails and no stale copy exists.
---@field force_refresh boolean|nil Skip cache reads. A failed refresh still serves a stale copy.
---@field silent_updates boolean|nil Fire on_data at most once. The refresh only updates the store.

---One in-flight fetch shared by all callers of a key.
---@class SwrCall
---@field listeners SwrListener[]
---@field handle { cancel: fun() }|nil

---@class SwrListener
---@field on_data fun(value: any, source: SwrSource)
---@field on_error fun(err: string)
---@field silent_updates boolean True when this listener accepts one delivery.
---@field got_data boolean True when this listener already received data.

---@type table<string, SwrCall>
local inflight = {}

---@param call SwrCall
---@param listener SwrListener
local function remove_listener(call, listener)
	for index, item in ipairs(call.listeners) do
		if item == listener then
			table.remove(call.listeners, index)
			return
		end
	end
end

---@param key string
---@param call SwrCall
---@param listener SwrListener
---@return { cancel: fun() }
local function initiator_handle(key, call, listener)
	return {
		cancel = function()
			remove_listener(call, listener)
			if inflight[key] == call then
				inflight[key] = nil
			end
			if call.handle and call.handle.cancel then
				call.handle.cancel()
			end
		end,
	}
end

---@param err string|nil
---@return string
local function failure_message(err)
	if err and err ~= "" then
		return err
	end
	return "Empty response"
end

---@param key string
---@return any|nil
local function read_stale(key)
	local entry = memory_cache.get_stale(key) or cache.get_stale(key)
	return entry and entry.value or nil
end

---@param listeners SwrListener[]
---@param key string
---@param ttl number
---@param value any
local function deliver_success(listeners, key, ttl, value)
	if ttl > 0 then
		memory_cache.set(key, value, ttl)
		cache.set(key, value, ttl)
	end
	for _, listener in ipairs(listeners) do
		if not (listener.silent_updates and listener.got_data) then
			listener.got_data = true
			listener.on_data(value, "network")
		end
	end
end

---@param listeners SwrListener[]
---@param key string
---@param ttl number
---@param message string
local function deliver_failure(listeners, key, ttl, message)
	local stale = ttl > 0 and read_stale(key) or nil
	for _, listener in ipairs(listeners) do
		if not listener.got_data then
			if stale ~= nil then
				listener.got_data = true
				listener.on_data(stale, "stale")
			else
				listener.on_error(message)
			end
		end
	end
end

---@param opts SwrOptions
---@return SwrListener
local function make_listener(opts)
	return {
		on_data = opts.on_data,
		on_error = opts.on_error,
		silent_updates = opts.silent_updates == true,
		got_data = false,
	}
end

---Adapts a (value, err) callback to the on_data and on_error options.
---@param on_done fun(value: any|nil, err: string|nil)
---@return { on_data: fun(value: any, source: string), on_error: fun(err: string) }
function M.callbacks(on_done)
	return {
		on_data = function(value, _)
			on_done(value, nil)
		end,
		on_error = function(err)
			on_done(nil, err)
		end,
	}
end

---Fetches the value for the key through the cache.
---Returns a handle with a cancel function. The handle is never nil.
---@param key string
---@param opts SwrOptions
---@return { cancel: fun() }
function M.fetch(key, opts)
	local ttl = tonumber(opts.ttl) or 0
	local force = opts.force_refresh == true
	local entry = nil

	if ttl > 0 and not force then
		entry = memory_cache.get_stale(key) or cache.get_stale(key)
		if entry then
			local now = os.time()
			local fresh = entry.expires_at == nil or now <= entry.expires_at
			if fresh then
				local remaining = entry.expires_at and math.max(1, entry.expires_at - now) or ttl
				memory_cache.set(key, entry.value, remaining)
				opts.on_data(entry.value, "cache")
				return { cancel = function() end }
			end
			opts.on_data(entry.value, "cache")
		end
	end
	-- The initial delivery above counts as data for this listener.

	local call = inflight[key]
	if call then
		local listener = make_listener(opts)
		if entry ~= nil and not force then
			listener.got_data = true
		end
		table.insert(call.listeners, listener)
		return {
			cancel = function()
				remove_listener(call, listener)
			end,
		}
	end

	---@type SwrCall
	call = { listeners = {} }
	inflight[key] = call
	local initiator = make_listener(opts)
	if entry ~= nil and not force then
		initiator.got_data = true
	end
	table.insert(call.listeners, initiator)

	call.handle = opts.fetch(function(value, err)
		inflight[key] = nil
		local listeners = call.listeners
		call.listeners = {}
		if err == nil and value ~= nil then
			deliver_success(listeners, key, ttl, value)
			return
		end
		deliver_failure(listeners, key, ttl, failure_message(err))
	end)

	return initiator_handle(key, call, initiator)
end

function M.clear_inflight()
	inflight = {}
end

return M
