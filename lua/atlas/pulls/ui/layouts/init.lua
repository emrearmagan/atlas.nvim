local config = require("atlas.config")
local provider_columns = require("atlas.pulls.ui.layouts.columns")
local utils = require("atlas.pulls.ui.layouts.utils")

local M = {}

local function group_by_repo(pulls)
	local groups, by_repo = {}, {}

	for _, pr in ipairs(utils.starred_first(pulls)) do
		local group = by_repo[pr.repo_full_name]
		if group == nil then
			group = { repo = pr.repo, pulls = {} }
			by_repo[pr.repo_full_name] = group
			table.insert(groups, group)
		end

		table.insert(group.pulls, pr)
	end

	return groups
end

---@type table<AtlasPullsViewLayout, fun(pulls: PullRequest[], columns: table[], opts: table): table[]>
local layouts = {
	compact = function(pulls, columns, opts)
		local rows = {}

		for _, pr in ipairs(utils.starred_first(pulls)) do
			table.insert(rows, utils.pr_row(pr, columns, opts))
			table.insert(rows, {
				name = "  " .. pr.repo.full_name,
				separator = true,
				_hl = { name = "AtlasTextMuted" },
				_item = { kind = "pr_meta", id = pr.id, repo = pr.repo, pr = pr },
			})
		end

		return rows
	end,
	plain = function(pulls, columns, opts)
		local rows = {}

		for _, pr in ipairs(utils.starred_first(pulls)) do
			table.insert(rows, utils.pr_row(pr, columns, opts))
		end

		return rows
	end,
	grouped = function(pulls, columns, opts)
		local rows = {}

		for _, group in ipairs(group_by_repo(pulls)) do
			if #rows > 0 then
				table.insert(rows, {})
			end

			local repo = group.repo.full_name
			local label = string.format("%s (%d)", repo, #group.pulls)
			table.insert(rows, {
				name = label,
				_hl = {
					name = {
						{ start_col = 0, end_col = #repo, hl_group = "AtlasColumnHeader" },
						{ start_col = #repo, end_col = #label, hl_group = "AtlasTextMuted" },
					},
				},
				_item = { kind = "repo", repo = group.repo },
			})

			for _, pr in ipairs(group.pulls) do
				table.insert(rows, utils.pr_row(pr, columns, opts))
			end
		end

		return rows
	end,
}

---@param layout AtlasPullsViewLayout|nil
---@return AtlasPullsViewLayout
function M.next(layout)
	return ({ compact = "plain", plain = "grouped", grouped = "compact" })[layout] or "plain"
end

---@param opts { width: integer, provider_id: AtlasPullsProviderId|nil, layout: AtlasPullsViewLayout|nil, view: AtlasPullsViewConfig|nil, reloading: table<string, boolean>|nil }
---@param pulls PullRequest[]
---@return string[], table<integer, table>, table[]
function M.render(opts, pulls)
	local layout = layouts[opts.layout] and opts.layout or "compact"
	local columns = provider_columns[opts.provider_id] or provider_columns.default

	local configure = config.options.pulls.columns
	if configure then
		columns = configure(vim.deepcopy(columns), { layout = layout, provider = opts.provider_id, view = opts.view })
		---@cast columns table[]
		for _, column in ipairs(columns) do
			if column.can_grow == nil then
				column.can_grow = false
			end
		end
	end

	return utils.render(opts, layouts[layout](pulls, columns, opts), columns)
end

return M
