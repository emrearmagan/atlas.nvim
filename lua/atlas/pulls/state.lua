---@class PullsState
---@field available_states PullsStateFilter[]
---@field view AtlasPullsViewConfig|nil
---@field layout AtlasPullsViewLayout|nil
---@field views AtlasPullsViewConfig[]
---@field bookmarks AtlasBookmarksState|nil
---@field query string
---@field is_loading boolean
---@field error string|nil
---@field current_user AtlasUser|nil
---@field pulls PullRequest[]
---@field current_page integer
---@field page_history PullsPage[]
---@field provider PullsProvider|nil
---@field instance string|nil
---@field starred_items AtlasStarredItem[]
---@field reloading_pr_keys table<string, boolean>
---@field reload_spinner_frame string
local M = {
	available_states = { "open", "merged", "declined" },
	view = nil,
	layout = nil,
	views = {},
	bookmarks = nil,
	query = "",
	is_loading = false,
	error = nil,
	current_user = nil,
	pulls = {},
	current_page = 1,
	page_history = {},
	provider = nil,
	instance = nil,
	starred_items = {},
	reloading_pr_keys = {},
	reload_spinner_frame = "⠋",
}

---@return AtlasPullsViewConfig|nil
function M.search_view()
	local bookmarks = M.bookmarks
	if bookmarks ~= nil and M.view == bookmarks.tab then
		local selection = bookmarks.selection
		return selection and selection.kind == "bookmark" and selection.view --[[@as AtlasPullsViewConfig]] or nil
	end
	return M.view
end

---@return PullsStateFilter[]
function M.selected_states()
	local view = M.search_view()
	if view == nil then
		return {}
	end
	local _, states = M.provider.resolve_search(view)
	return states
end

---@param repo_id string
---@param pr_id string|number
---@return boolean
function M.is_pr_reloading(repo_id, pr_id)
	return M.reloading_pr_keys[repo_id .. ":" .. tostring(pr_id)] == true
end

---@return PullsPage|nil
function M.loaded_page()
	if M.page_history[M.current_page] == nil and M.is_loading then
		return M.page_history[M.current_page - 1]
	end
	return M.page_history[M.current_page]
end

return M
