local M = {}

---@class AtlasStorageTarget
---@field ref string
---@field host string
---@field repo_full_name string
---@field kind "pr"|"branch"
---@field id string Pull request number or branch name.

---@param value any
---@return string
local function text(value)
	return vim.trim(tostring(value or ""))
end

---@return string
function M.root()
	return vim.fs.joinpath(vim.fn.stdpath("data"), "atlas")
end

---@param value { host: string, repo_full_name: string, kind: "pr"|"branch", id: string|integer }
---@return AtlasStorageTarget|nil, string|nil
function M.target(value)
	if type(value) ~= "table" then
		return nil, "A pull request or branch target is required"
	end

	local host = text(value.host):lower()
	local repo_full_name = text(value.repo_full_name):lower()
	local id = text(value.id)
	local valid_id = (value.kind == "pr" and id:match("^%d+$")) or (value.kind == "branch" and id ~= "")
	if
		not valid_id
		or host == ""
		or repo_full_name == ""
		or host:find("/", 1, true)
		or repo_full_name:find("..", 1, true)
	then
		return nil, "Invalid target"
	end

	local folder = id:gsub("[^%w._-]", function(char)
		return string.format("%%%02X", char:byte())
	end)
	return {
		ref = string.format("%s/%s/%s-%s", host, repo_full_name, value.kind, folder),
		host = host,
		repo_full_name = repo_full_name,
		kind = value.kind,
		id = id,
	},
		nil
end

---@param ref string Like "github.com/owner/repo/pr-42" or "github.com/owner/repo/branch-feat%2Flogin".
---@return AtlasStorageTarget|nil, string|nil
function M.parse(ref)
	local parts = vim.split(text(ref), "/", { plain = true })
	local kind, folder = parts[#parts]:match("^(%a+)%-(.+)$")
	if #parts < 3 or not kind then
		return nil, "Invalid target"
	end

	return M.target({
		host = parts[1],
		repo_full_name = table.concat(parts, "/", 2, #parts - 1),
		kind = kind,
		id = folder:gsub("%%(%x%x)", function(hex)
			return string.char(tonumber(hex, 16))
		end),
	})
end

---@param target AtlasStorageTarget
---@return string
function M.dir(target)
	return vim.fs.joinpath(M.root(), target.ref)
end

function M.prune()
	local dirs = vim.fn.globpath(M.root(), "**/", false, true)
	table.sort(dirs, function(left, right)
		return #left > #right
	end)
	for _, dir in ipairs(dirs) do
		vim.fn.delete(dir, "d")
	end
end

---@param path string
---@return table|nil, string|nil
function M.read(path)
	if vim.fn.filereadable(path) == 0 then
		return nil, nil
	end
	local ok, value = pcall(function()
		return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
	end)
	if not ok or type(value) ~= "table" then
		return nil, "Unable to read " .. path
	end
	return value, nil
end

---@param path string
---@param value table
---@return string|nil
function M.write(path, value)
	local directory = vim.fs.dirname(path)
	local mkdir_ok, created = pcall(vim.fn.mkdir, directory, "p")
	if not mkdir_ok or (created == 0 and vim.fn.isdirectory(directory) == 0) then
		return "Unable to create " .. directory
	end
	-- indent is 0.12+, and 0.10 errors on any options argument, even nil
	local ok, encoded
	if vim.fn.has("nvim-0.12") == 1 then
		ok, encoded = pcall(vim.json.encode, value, { indent = "  " })
	else
		ok, encoded = pcall(vim.json.encode, value)
	end
	if not ok then
		return "Unable to encode " .. path
	end
	local temp = path .. ".tmp." .. tostring(vim.uv.hrtime())
	local write_ok, result = pcall(vim.fn.writefile, vim.split(encoded, "\n", { plain = true }), temp)
	if not write_ok or result ~= 0 then
		vim.fn.delete(temp)
		return "Unable to write " .. path
	end
	local renamed, err = vim.uv.fs_rename(temp, path)
	if not renamed then
		vim.fn.delete(temp)
		return "Unable to save " .. path .. ": " .. tostring(err)
	end
	return nil
end

---@param path string
---@return string|nil
function M.delete(path)
	if vim.fn.filereadable(path) == 1 and vim.fn.delete(path) ~= 0 then
		return "Unable to delete " .. path
	end
	M.prune()
	return nil
end

return M
