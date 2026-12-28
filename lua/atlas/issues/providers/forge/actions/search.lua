local M = {}

local picker = require("atlas.ui.picker")
local query = require("atlas.issues.providers.forge.query")
local search_prompt = require("atlas.providers.forge.completion.search")

---@param service ForgeService
---@param api ForgeIssuesApi
function M.new(service, api)
	local provider_id = service.id
	local name = service.name
	local actions = {}

	local function select_repository(title, include_all, on_select, on_cancel)
		local initial = include_all and { { label = "All repositories", repo = "" } } or {}
		picker.search({
			title = title,
			initial_items = initial,
			fetch_on_open = false,
			format_item = function(item)
				return item.label
			end,
			fetch = function(term, done)
				if vim.trim(term) == "" then
					done(initial, nil)
					return nil
				end
				return api.search_repositories(term, function(repositories, err)
					if err then
						done(nil, err)
						return
					end
					local items = {}
					for _, repo in ipairs(repositories or {}) do
						items[#items + 1] = { id = repo, label = repo, repo = repo }
					end
					done(items, nil)
				end)
			end,
			on_select = function(item)
				on_select(item.repo)
			end,
			on_cancel = on_cancel,
		})
	end

	function actions.search(ctx, done)
		select_repository("Search Issues - Repository", true, function(repo)
			require("atlas.commands.search").open({
				title = repo ~= "" and ("Search " .. repo .. " Issues") or ("Search " .. name .. " Issues"),
				repository = repo ~= "" and repo or nil,
				issues = ctx.provider,
			})
			done(nil, nil)
		end, function()
			done(nil, nil)
		end)
	end

	function actions.open_repo(ctx, done)
		select_repository("Open Repo", false, function(repo)
			require("atlas").open(
				"issues",
				provider_id,
				{ initial_view = ctx.provider.search_view({ repository = repo }) }
			)
			done(nil, nil)
		end, function()
			done(nil, nil)
		end)
	end

	function actions.browse_repositories(ctx, done)
		select_repository("Browse Repository", false, function(repo)
			require("atlas.ui.repository").open(repo, ctx.provider)
			done(nil, nil)
		end, function()
			done(nil, nil)
		end)
	end

	function actions.can_edit()
		local state = require("atlas.issues.state")
		return state.provider ~= nil and state.provider.id == provider_id and state.search_view() ~= nil,
			"No active " .. name .. " issue search"
	end

	function actions.edit(_, done)
		local state = require("atlas.issues.state")
		local view = state.search_view()
		if actions.can_edit() then
			search_prompt.edit(
				service,
				"issues",
				(state.query ~= "" and state.query or query.resolve(view)) .. " ",
				function(value)
					if not actions.can_edit() or state.search_view() ~= view then
						return
					end
					local ok, err = query.apply(view, value)
					if not ok then
						require("atlas.core.notify").error(err)
						return
					end
					require("atlas.issues.ui.dashboard.controller").refresh_view()
				end
			)
		end
		done(nil, nil)
	end

	return actions
end

return M
