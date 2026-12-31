-- Neovim API stubs for Busted.

if vim ~= nil then
	return
end

local function json_encode(value)
	local value_type = type(value)
	if value_type == "string" then
		return '"' .. value:gsub('[\\"]', "\\%0"):gsub("\n", "\\n") .. '"'
	elseif value_type == "number" or value_type == "boolean" then
		return tostring(value)
	elseif value_type == "table" then
		local is_array = #value > 0
		for index = 1, #value do
			if value[index] == nil then
				is_array = false
				break
			end
		end
		if is_array then
			local items = {}
			for index = 1, #value do
				table.insert(items, json_encode(value[index]))
			end
			return "[" .. table.concat(items, ",") .. "]"
		end
		local keys = {}
		for key in pairs(value) do
			table.insert(keys, key)
		end
		table.sort(keys, function(a, b)
			return tostring(a) < tostring(b)
		end)
		local parts = {}
		for _, key in ipairs(keys) do
			table.insert(parts, string.format('"%s":%s', tostring(key), json_encode(value[key])))
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return "null"
end

local function strchars(text)
	local _, count = text:gsub("[^\128-\191]", "")
	return count
end

local ESCAPES = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" }

-- Minimal JSON decoder for specs. Handles the shapes the specs encode:
-- objects, arrays, strings, numbers, true, false, null.
local function json_decode(raw)
	local pos = 1

	local function skip()
		pos = raw:find("[^ \t\r\n]", pos) or #raw + 1
	end

	local function decode_string()
		pos = pos + 1
		local out = {}
		while true do
			local char = raw:sub(pos, pos)
			if char == "" then
				error("unterminated string")
			end
			if char == '"' then
				pos = pos + 1
				return table.concat(out)
			end
			if char == "\\" then
				local next_char = raw:sub(pos + 1, pos + 1)
				table.insert(out, ESCAPES[next_char] or next_char)
				pos = pos + 2
			else
				table.insert(out, char)
				pos = pos + 1
			end
		end
	end

	local function decode_number()
		local value = raw:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
		if not value then
			error("invalid number at " .. pos)
		end
		pos = pos + #value
		return tonumber(value)
	end

	local decode
	function decode()
		skip()
		local char = raw:sub(pos, pos)
		if char == "{" then
			pos = pos + 1
			local object = {}
			skip()
			if raw:sub(pos, pos) == "}" then
				pos = pos + 1
				return object
			end
			while true do
				skip()
				local key = decode_string()
				skip()
				pos = pos + 1 -- colon
				object[key] = decode()
				skip()
				local separator = raw:sub(pos, pos)
				pos = pos + 1
				if separator == "}" then
					return object
				end
			end
		elseif char == "[" then
			pos = pos + 1
			local array = {}
			skip()
			if raw:sub(pos, pos) == "]" then
				pos = pos + 1
				return array
			end
			while true do
				array[#array + 1] = decode()
				skip()
				local separator = raw:sub(pos, pos)
				pos = pos + 1
				if separator == "]" then
					return array
				end
			end
		elseif char == '"' then
			return decode_string()
		elseif raw:sub(pos, pos + 3) == "true" then
			pos = pos + 4
			return true
		elseif raw:sub(pos, pos + 4) == "false" then
			pos = pos + 5
			return false
		elseif raw:sub(pos, pos + 3) == "null" then
			pos = pos + 4
			return nil
		else
			return decode_number()
		end
	end

	return decode()
end

-- Deterministic 64-hex digest stand-in for specs. Two arithmetic lanes avoid
-- bit operator dependencies across Lua versions.
local function sha256(value)
	local lane_a, lane_b = 5381, 52711
	for index = 1, #value do
		local byte = value:byte(index)
		lane_a = (lane_a * 33 + byte) % 4294967296
		lane_b = (lane_b * 31 + byte + index) % 4294967296
	end
	return string.format("%032x%032x", lane_a, lane_b)
end

local function deepcopy(value, seen)
	if type(value) ~= "table" then
		return value
	end
	seen = seen or {}
	if seen[value] then
		return seen[value]
	end
	local copy = {}
	seen[value] = copy
	for key, item in pairs(value) do
		copy[deepcopy(key, seen)] = deepcopy(item, seen)
	end
	return setmetatable(copy, getmetatable(value))
end

_G.vim = {
	-- Sentinel used by the Neovim C layer for JSON null / GraphQL null values.
	NIL = {},
	o = { background = "dark" },
	g = {},
	deepcopy = deepcopy,

	split = function(s, sep, opts)
		local plain = opts and opts.plain
		local result = {}
		local from = 1
		while true do
			local start, finish = s:find(sep, from, plain)
			if not start then
				table.insert(result, s:sub(from))
				break
			end
			table.insert(result, s:sub(from, start - 1))
			from = finish + 1
		end
		if opts and opts.trimempty then
			while result[#result] == "" do
				table.remove(result)
			end
			while result[1] == "" do
				table.remove(result, 1)
			end
		end
		return result
	end,

	-- Run scheduled callbacks immediately in tests.
	schedule = function(fn)
		fn()
	end,
	schedule_wrap = function(fn)
		return fn
	end,

	trim = function(value)
		return value:match("^%s*(.-)%s*$")
	end,

	pesc = function(value)
		return (value:gsub("[%(%)%.%%%+%-%*%?%[%]%^%$]", "%%%0"))
	end,

	fs = {
		basename = function(path)
			return path:match("[^/]*$")
		end,
		dirname = function(path)
			return path:match("^(.+)/[^/]*$") or (path:sub(1, 1) == "/" and "/" or ".")
		end,
		joinpath = function(...)
			return (table.concat({ ... }, "/"):gsub("//+", "/"))
		end,
		normalize = function(path)
			return (path:gsub("^~", os.getenv("HOME") or ""))
		end,
	},

	lsp = {
		protocol = {
			CompletionItemKind = { Text = 1, Reference = 18 },
			ErrorCodes = { MethodNotFound = -32601, InternalError = -32603, RequestCancelled = -32800 },
			Methods = {
				initialize = "initialize",
				shutdown = "shutdown",
				exit = "exit",
				dollar_cancelRequest = "$/cancelRequest",
				textDocument_completion = "textDocument/completion",
			},
		},
	},

	filetype = {
		match = function()
			return nil
		end,
	},

	keymap = {
		set = function() end,
		del = function() end,
	},

	api = {
		nvim_create_namespace = function()
			return 1
		end,

		nvim_create_augroup = function()
			return 1
		end,

		nvim_create_autocmd = function()
			return 1
		end,
	},

	tbl_map = function(fn, values)
		local out = {}
		for key, value in pairs(values) do
			out[key] = fn(value)
		end
		return out
	end,

	tbl_filter = function(fn, values)
		local out = {}
		for _, value in ipairs(values) do
			if fn(value) then
				table.insert(out, value)
			end
		end
		return out
	end,

	tbl_extend = function(behavior, ...)
		assert(
			behavior == "keep" or behavior == "force" or behavior == "error",
			"vim.tbl_extend: unsupported behavior " .. tostring(behavior)
		)
		local out = {}
		for index = 1, select("#", ...) do
			for k, v in pairs(select(index, ...) or {}) do
				if out[k] == nil or behavior == "force" then
					out[k] = v
				elseif behavior == "error" then
					error("vim.tbl_extend: key found in more than one map: " .. tostring(k))
				end
			end
		end
		return out
	end,

	tbl_deep_extend = function(behavior, ...)
		assert(behavior == "force", "vim.tbl_deep_extend: unsupported behavior " .. tostring(behavior))
		local function merge(dst, src)
			for k, v in pairs(src or {}) do
				if type(v) == "table" and type(dst[k]) == "table" then
					dst[k] = merge(merge({}, dst[k]), v)
				else
					dst[k] = v
				end
			end
			return dst
		end
		local out = {}
		for index = 1, select("#", ...) do
			merge(out, select(index, ...))
		end
		return out
	end,

	list_extend = function(dst, src)
		for _, v in ipairs(src or {}) do
			table.insert(dst, v)
		end
		return dst
	end,

	tbl_keys = function(t)
		local keys = {}
		for k in pairs(t) do
			table.insert(keys, k)
		end
		return keys
	end,

	env = { HOME = os.getenv("HOME") or "" },

	json = { encode = json_encode, decode = json_decode },

	base64 = {
		encode = function(value)
			return "base64-stub:" .. tostring(value)
		end,
		decode = function(value)
			return tostring(value):gsub("^base64%-stub:", "")
		end,
	},

	log = {
		levels = { TRACE = 0, DEBUG = 1, INFO = 2, WARN = 3, ERROR = 4, OFF = 5 },
		new = function()
			return {
				debug = function() end,
				info = function() end,
				warn = function() end,
				error = function() end,
			}
		end,
	},

	uv = {
		fs_stat = function()
			return nil
		end,
	},

	fn = {
		-- Layout fixtures use one-cell characters, including accented text and icons.
		strdisplaywidth = strchars,
		strchars = strchars,
		strcharpart = function(text, start, length)
			local chars = {}
			for char in text:gmatch("[^\128-\191][\128-\191]*") do
				chars[#chars + 1] = char
			end
			return table.concat(chars, "", start + 1, math.min(#chars, start + length))
		end,
		fnamemodify = function(path, _)
			return path
		end,
		json_decode = json_decode,
		json_encode = json_encode,
		sha256 = sha256,
		stdpath = function(_)
			return "/tmp"
		end,
		mkdir = function() end,
	},
}
