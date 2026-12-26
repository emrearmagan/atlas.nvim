-- In-memory file system for specs that exercise file-backed caches.
-- Install before requiring the module under test; uninstall in after_each.

local M = {}

local files, dirs
local saved_fn

local function basename(path)
	return path:match("[^/]+$") or path
end

local function glob_to_lua(pattern)
	local out = {}
	for index = 1, #pattern do
		local char = pattern:sub(index, index)
		if char == "*" then
			table.insert(out, ".*")
		elseif char:match("[%.%+%-%[%]%?%^%$%(%)%%]") then
			table.insert(out, "%" .. char)
		else
			table.insert(out, char)
		end
	end
	return "^" .. table.concat(out) .. "$"
end

---Installs the stubs into vim.fn. Returns the live { files, dirs } tables.
---@param root string The value vim.fn.stdpath returns while installed.
---@return { files: table<string, string[]>, dirs: table<string, boolean> }
function M.install(root)
	saved_fn = vim.fn
	files, dirs = {}, {}
	vim.fn = vim.tbl_extend("force", saved_fn, {
		stdpath = function(_)
			return root
		end,
		isdirectory = function(path)
			return dirs[path] and 1 or 0
		end,
		mkdir = function(path)
			dirs[path] = true
		end,
		globpath = function(dir, pattern, _, as_list)
			local expression = glob_to_lua(pattern)
			local matches = {}
			for path in pairs(files) do
				if path:sub(1, #dir + 1) == dir .. "/" and basename(path):match(expression) then
					table.insert(matches, path)
				end
			end
			table.sort(matches)
			if as_list then
				return matches
			end
			return table.concat(matches, "\n")
		end,
		filereadable = function(path)
			return files[path] and 1 or 0
		end,
		readfile = function(path)
			local lines = files[path]
			if not lines then
				return nil
			end
			local copy = {}
			for index, line in ipairs(lines) do
				copy[index] = line
			end
			return copy
		end,
		writefile = function(lines, path)
			local copy = {}
			for index, line in ipairs(lines) do
				copy[index] = line
			end
			files[path] = copy
			local parent = path:match("^(.+)/[^/]+$")
			while parent do
				dirs[parent] = true
				parent = parent:match("^(.+)/[^/]+$")
			end
		end,
		delete = function(target, flags)
			if flags == "rf" then
				for path in pairs(files) do
					if path == target or path:sub(1, #target + 1) == target .. "/" then
						files[path] = nil
					end
				end
				for path in pairs(dirs) do
					if path == target or path:sub(1, #target + 1) == target .. "/" then
						dirs[path] = nil
					end
				end
				return 0
			end
			if files[target] then
				files[target] = nil
				return 0
			end
			return 1
		end,
		fnamemodify = function(path, _)
			return basename(path)
		end,
	})
	return { files = files, dirs = dirs }
end

function M.uninstall()
	if saved_fn then
		vim.fn = saved_fn
		saved_fn = nil
	end
end

return M
