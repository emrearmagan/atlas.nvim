local utils = require("atlas.core.utils")

local M = {}

-- Remote repository of each Git root, false when it has none.
---@type table<string, AtlasTarget|false>
local repositories = {}

---@param buf integer
---@return { root: string, path: string }|nil file
function M.file(buf)
	local name = vim.api.nvim_buf_get_name(buf)
	local root = vim.bo[buf].buftype == "" and name ~= "" and vim.fs.root(name, ".git") or nil
	local path = utils.relative_path(root, name)
	return path and { root = root, path = path } or nil
end

---@param root string
---@param on_done fun(repository: AtlasTarget|nil)
---@return { cancel: fun() }|nil
function M.repository(root, on_done)
	if repositories[root] ~= nil then
		on_done(repositories[root] or nil)
		return nil
	end
	-- Loaded here, so setup stays light.
	return require("atlas.core.git").local_repository(root, function(found)
		repositories[root] = found or false
		on_done(found)
	end)
end

return M
