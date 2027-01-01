local M = {}

local json = require("atlas.core.json")

---@param raw any
---@return AtlasUser|nil
function M.to_user(raw)
	raw = json.nilify(raw)
	if type(raw) ~= "table" then
		return nil
	end
	local id = json.safe_str(raw.id) or ""
	if id == "" then
		return nil
	end
	local name = json.safe_str(raw.name) or ""
	local display_name = json.safe_str(raw.displayName) or ""
	if name == "" then
		name = display_name ~= "" and display_name or id
	end
	return {
		id = id,
		name = name,
		username = display_name ~= "" and display_name or name,
	}
end

return M
