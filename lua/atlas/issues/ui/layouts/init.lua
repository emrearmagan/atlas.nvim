local board = require("atlas.issues.ui.layouts.board")
local config = require("atlas.config")
local provider_columns = require("atlas.issues.ui.layouts.columns")
local spinner = require("atlas.ui.components.spinner")
local utils = require("atlas.issues.ui.layouts.utils")

local M = {}

-- Compact shows these under each issue.
---@type table<string, fun(issue: Issue): string[]>
local meta_parts = {
	github = function(issue)
		---@cast issue GitHubIssue
		return { issue.repo_full_name, issue.type and issue.type.name or "" }
	end,
	gitea = function(issue)
		return { issue.repo_full_name, utils.due_text(issue) }
	end,
	gitlab = function(issue)
		---@cast issue GitLabIssue
		return { issue.project_path or "", issue.type and issue.type.name or "", utils.due_text(issue) }
	end,
	jira = function(issue)
		---@cast issue JiraIssue
		return {
			issue.type and issue.type.name or "",
			issue.priority or "",
			utils.due_text(issue),
			issue.story_points and (tostring(issue.story_points) .. " pts") or "",
		}
	end,
	azure = function(issue)
		return {
			issue.type and issue.type.name or "",
			utils.due_text(issue),
			issue.story_points and (tostring(issue.story_points) .. " pts") or "",
		}
	end,
	default = function(issue)
		return {
			issue.type and issue.type.name or "",
			utils.due_text(issue),
			issue.story_points and (tostring(issue.story_points) .. " pts") or "",
		}
	end,
}
meta_parts.forgejo = meta_parts.gitea
meta_parts.linear = meta_parts.jira

---@type table<"plain"|"compact", fun(issues: Issue[], columns: table[], opts: table): table[]>
local layouts = {
	plain = function(_, columns, opts)
		local collapsed = opts.collapsed or {}
		local has_parents = false
		for _, group in ipairs(opts.groups) do
			has_parents = has_parents or #group.children > 0
		end

		local leaf = has_parents and "  " or ""
		local rows = {}

		for _, group in ipairs(opts.groups) do
			local prefix = #group.children == 0 and leaf or collapsed[group.issue.key] and "▸ " or "▾ "
			local row = utils.issue_row(group.issue, columns, opts, prefix)
			row.children = {}
			for _, child in ipairs(group.children) do
				table.insert(row.children, utils.issue_row(child, columns, opts, "    "))
			end

			table.insert(rows, row)
		end

		return rows
	end,
	compact = function(issues, columns, opts)
		local parts = meta_parts[opts.provider_id] or meta_parts.default
		local rows = {}

		for _, issue in ipairs(issues) do
			local row = utils.issue_row(issue, columns, opts)
			table.insert(rows, row)

			local text = utils.join(parts(issue))
			if text ~= "" then
				table.insert(rows, {
					name = "  " .. text,
					separator = true,
					_hl = { name = "AtlasTextMuted" },
					_item = { kind = "issue_meta", issue = issue },
				})
			else
				row.separator = true
			end
		end

		return rows
	end,
}

---@param layout AtlasIssuesViewLayout|nil
---@param provider_id AtlasIssuesProviderId|nil
---@return AtlasIssuesViewLayout
function M.resolve(layout, provider_id)
	if layout == "compact" or (layout == "board" and board[provider_id]) then
		return layout
	end

	return "plain"
end

---@param layout AtlasIssuesViewLayout|nil
---@param provider_id AtlasIssuesProviderId|nil
---@return AtlasIssuesViewLayout
function M.next(layout, provider_id)
	local next_layout = { plain = "compact", compact = "board", board = "plain" }
	return M.resolve(next_layout[M.resolve(layout, provider_id)], provider_id)
end

---@param opts { width: integer, provider_id: AtlasIssuesProviderId|nil, layout: AtlasIssuesViewLayout|nil, view: IssuesViewConfig|nil, groups: IssuesGroup[]|nil, collapsed: table<string, boolean>|nil, reloading: table<string, boolean>|nil, loading: boolean|nil, statuses: JiraIssueStatus[]|nil, first_column: integer|nil }
---@param issues Issue[]
---@return string[], table<integer, table>, table[]
function M.render(opts, issues)
	local layout = M.resolve(opts.layout, opts.provider_id)
	if layout == "board" then
		return board.render(opts, issues, board[opts.provider_id])
	end

	local columns = provider_columns[opts.provider_id] or provider_columns.default

	local configure = config.options.issues.columns
	if configure then
		columns = configure(vim.deepcopy(columns), { layout = layout, provider = opts.provider_id, view = opts.view })
		---@cast columns table[]
		for _, column in ipairs(columns) do
			if column.can_grow == nil then
				column.can_grow = false
			end
		end
	end

	local rows = layouts[layout](issues, columns, opts)
	if opts.loading then
		vim.list_extend(rows, { {}, { name = spinner.with_text("Loading...") } })
	end

	return utils.render(opts, rows, columns)
end

return M
