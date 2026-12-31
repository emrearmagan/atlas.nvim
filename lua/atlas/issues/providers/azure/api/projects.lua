local M = {}

local service = require("atlas.providers.azure.client")
local config = require("atlas.config")

---@param on_done fun(projects: table[]|nil, err: string|nil)
---@param opts { force_refresh?: boolean }|nil
---@return { cancel: fun() }|nil
function M.fetch_projects(on_done, opts)
	opts = opts or {}
	return service.request_cached("issue-projects", config.cache_ttl("projects"), function(done)
		return service.fetch_all("/_apis/projects", {}, { action = "Fetch projects" }, function(projects, err)
			done(projects, err)
		end)
	end, on_done, { force_refresh = opts.force_refresh, silent_updates = true })
end

return M
