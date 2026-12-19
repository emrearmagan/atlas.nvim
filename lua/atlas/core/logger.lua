local M = {}

M.path = vim.fs.joinpath(vim.fn.stdpath("log"), "atlas.log")

---@alias AtlasLogLevel "INFO"|"WARN"|"ERROR"
---@type table<integer, AtlasLogLevel>
local LEVEL_NAMES = {
	[vim.log.levels.INFO] = "INFO",
	[vim.log.levels.WARN] = "WARN",
	[vim.log.levels.ERROR] = "ERROR",
}

---@param s string
---@return string
local function sanitize(s)
	local out = tostring(s):gsub("\r", " "):gsub("\n", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
	return out
end

---@param value any
---@return string
local function to_text(value)
	if type(value) == "string" then
		return sanitize(value)
	end
	return sanitize(vim.inspect(value))
end

---@param context any
---@return string
local function context_suffix(context)
	if context == nil then
		return ""
	end

	if type(context) ~= "table" then
		return " | " .. to_text(context)
	end

	local keys = vim.tbl_keys(context)
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)

	local parts = vim.tbl_map(function(key)
		return string.format("%s=%s", tostring(key), to_text(context[key]))
	end, keys)

	if #parts == 0 then
		return ""
	end

	return " | " .. table.concat(parts, ", ")
end

local function enforce_max_size(path)
	local max_bytes = 1024 * 1024

	local st = vim.uv.fs_stat(path)
	if not st or not st.size or st.size <= max_bytes then
		return
	end

	local lines = vim.fn.readfile(path)
	if #lines == 0 then
		return
	end

	-- Keep newest tail that fits max_bytes (approx by byte length of lines + newlines).
	local first = #lines + 1
	local total = 0
	for i = #lines, 1, -1 do
		local line = lines[i]
		local cost = #line + 1
		if total + cost > max_bytes then
			break
		end
		first = i
		total = total + cost
	end

	vim.fn.writefile(vim.list_slice(lines, first), path)
end

---@param level AtlasLogLevel
---@param message any
---@param context table|nil
---@return string
local function format(level, message, context)
	return string.format(
		"%s [%s] %s%s\n",
		os.date("%Y-%m-%dT%H:%M:%S"),
		level,
		to_text(message),
		context_suffix(context)
	)
end

vim.fn.mkdir(vim.fs.dirname(M.path), "p")
enforce_max_size(M.path)

local log = vim.log.new
	and vim.log.new({
		name = "atlas",
		level = vim.log.levels.INFO,
		format_func = function(min_level, level, message, context)
			if level < min_level then
				return nil
			end
			return format(LEVEL_NAMES[level], message, context)
		end,
	})

---@param level AtlasLogLevel
---@param message any
---@param context table|nil
local function write(level, message, context)
	if log ~= nil then
		log[level:lower()](message, context)
		return
	end

	local file = io.open(M.path, "a")
	if file then
		file:write(format(level, message, context))
		file:close()
	end
end

---@param message any
---@param context table|nil
function M.loginfo(message, context)
	write("INFO", message, context)
end

---@param message any
---@param context table|nil
function M.logwarn(message, context)
	write("WARN", message, context)
end

---@param message any
---@param context table|nil
function M.logerror(message, context)
	write("ERROR", message, context)
end

function M.clear()
	local file = io.open(M.path, "w")
	if file then
		file:close()
	end
end

return M
