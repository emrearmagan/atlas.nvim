local client = require("atlas.providers.linear.client")
local json = require("atlas.core.json")
local mapper = require("atlas.providers.linear.mapper")

local M = {
	-- list_members = nil,
	-- get_assignable_users = nil,
}
---@cast M AtlasUsersCapability

---@param on_done fun(user: AtlasUser|nil, err: string|nil)
---@return { job_id: integer, cancel: fun() }|nil
function M.fetch_user(on_done)
	local cache_key = "linear:current_user"
	local cached, hit = client.get_persistent_cache(cache_key)
	if hit then
		on_done(mapper.to_user(cached), nil)
		return nil
	end
	return client.graphql("query AtlasViewer { viewer { id name displayName } }", nil, function(result, err)
		if err then
			on_done(nil, err)
			return
		end
		local raw = json.safe_table(result).viewer
		local user = mapper.to_user(raw)
		if not user then
			on_done(nil, "Linear response is missing the current user")
			return
		end
		client.set_persistent_cache(cache_key, raw)
		on_done(user, nil)
	end, { action = "Fetch current user" })
end

return M
