local M = {}

M.path = vim.fs.joinpath(vim.fn.stdpath("log"), "atlas.log")

---@alias AtlasLogLevel "INFO"|"WARN"|"ERROR"
---@type table<integer, AtlasLogLevel>
local LEVEL_NAMES = {
	[vim.log.levels.INFO] = "INFO",
	[vim.log.levels.WARN] = "WARN",
	[vim.log.levels.ERROR] = "ERROR",
}

local MASKS = {
	{ "%f[%w+.-](%a[%w+.-]*://)[^/@%s]+@", "%1***@" }, -- user:password@ in URLs
	{ "([?&][^?=&#%s]+=)[^&#%s]+", "%1***" }, -- URL query values
	{ "(Bearer%s+)[^%s\"',}]+", "%1***" },
	{ "(Basic%s+)[^%s\"',}]+", "%1***" },
	{ "([Aa]uthorization:%s*%a+%s+)[^%s\"',}]+", "%1***" }, -- any scheme, like Gitea's "token <x>"
	{ "%f[%w_]gh[opsur]_%w+", "***" }, -- GitHub tokens
	{ "%f[%w_]github_pat_[%w_]+", "***" },
	{ "%f[%w_]glpat%-[%w_%-]+", "***" }, -- GitLab tokens
	{ "%f[%w_]ATATT[%w_%-=]+", "***" }, -- Atlassian tokens
}
local SECRET_KEYS = { "token", "secret", "password", "authorization", "jwt", "signature" }

---@param key string
---@return boolean
local function is_secret(key)
	key = key:lower()
	for _, word in ipairs(SECRET_KEYS) do
		if key:find(word, 1, true) then
			return true
		end
	end
	return false
end

---@param line string
---@return string
local function mask(line)
	for _, rule in ipairs(MASKS) do
		line = line:gsub(rule[1], rule[2])
	end
	-- access_token = "...", "token":"...", ["PRIVATE-TOKEN"] = "..."
	line = line:gsub("%f[%w_%-]([%w_%-]+)([\"']?%]?%s*[:=]%s*)([\"'])(.-)%3", function(key, separator, quote)
		if is_secret(key) then
			return key .. separator .. quote .. "***" .. quote
		end
	end)
	-- token=..., PRIVATE-TOKEN: ...
	return (
		line:gsub("%f[%w_%-]([%w_%-]+)(%s*[:=]%s*)([^%s\"',}&]+)", function(key, separator)
			if is_secret(key) then
				return key .. separator .. "***"
			end
		end)
	)
end

---@param value any
---@return string
local function to_text(value)
	local text = type(value) == "string" and value or vim.inspect(value)
	return vim.trim((text:gsub("%s+", " ")))
end

local function enforce_max_size(path)
	local st = vim.uv.fs_stat(path)
	if st and st.size > 1024 * 1024 then
		vim.uv.fs_rename(path, path .. ".old")
	end
end

---@param level AtlasLogLevel
---@param message any
---@param context any
---@return string
local function format(level, message, context)
	local line = string.format("%s [%s] %s", os.date("%Y-%m-%dT%H:%M:%S"), level, to_text(message))
	if type(context) == "table" then
		local parts = {}
		for key, value in pairs(context) do
			table.insert(parts, to_text(key) .. "=" .. to_text(value))
		end
		table.sort(parts)
		if #parts > 0 then
			line = line .. " | " .. table.concat(parts, ", ")
		end
	elseif context ~= nil then
		line = line .. " | " .. to_text(context)
	end
	return mask(line) .. "\n"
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
	os.remove(M.path .. ".old")
end

return M
