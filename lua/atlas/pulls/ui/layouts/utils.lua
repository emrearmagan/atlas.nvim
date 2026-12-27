local icons = require("atlas.ui.shared.icons")
local presentation = require("atlas.pulls.ui.presentation")
local spinner = require("atlas.ui.components.spinner")
local table_tree = require("atlas.ui.components.table_tree")
local utils = require("atlas.ui.shared.utils")

local M = {}

local STAR_ICON, STAR_HIGHLIGHT = icons.get("star")
local STATE_ICONS = {
	open = { icons.get("pr") },
	draft = { icons.get("draft_pr") },
	merged = { icons.get("merged_pr") },
	declined = { icons.get("declined_pr") },
}

---@param pulls PullRequest[]
---@return PullRequest[]
function M.starred_first(pulls)
	local starred, rest = {}, {}

	for _, pr in ipairs(pulls) do
		table.insert(pr.is_starred and starred or rest, pr)
	end

	return vim.list_extend(starred, rest)
end

---@param pr PullRequest
---@param opts table
---@param reference string
---@param suffix string|nil
---@return string, table[]
function M.title(pr, opts, reference, suffix)
	local state = STATE_ICONS[pr.state]
	local icon, icon_hl = state[1], state[2]
	if opts.reloading and opts.reloading[pr.repo_full_name .. ":" .. tostring(pr.id)] then
		icon, icon_hl = spinner.frame(), "AtlasTextMuted"
	end

	local text = icon .. " "
	local spans = { { start_col = 0, end_col = #icon, hl_group = icon_hl } }

	if pr.is_starred then
		table.insert(spans, { start_col = #text, end_col = #text + #STAR_ICON, hl_group = STAR_HIGHLIGHT })
		text = text .. STAR_ICON .. " "
	end

	local ref = reference .. tostring(pr.id)
	table.insert(spans, { start_col = #text, end_col = #text + #ref, hl_group = "AtlasTextMuted" })
	text = text .. ref .. " " .. pr.title

	if suffix then
		text = text .. "  "
		table.insert(spans, { start_col = #text, end_col = #text + #suffix, hl_group = "AtlasTextMuted" })
		text = text .. suffix
	end

	return text, spans
end

---@param pr PullRequest
---@return string
function M.comments(pr)
	return tostring(pr.comments_count)
end

---@param pr PullRequest
---@return string, string
function M.author(pr)
	local handle = presentation.user_handle(pr.author)
	return string.format("%s %s", icons.get("user"), utils.shorten_name(handle, 20)), presentation.author_hl(handle)
end

---@param pr PullRequest
---@return string, string
function M.created(pr)
	return utils.relative_time(pr.created_on), "AtlasTextMuted"
end

---@param pr PullRequest
---@return string, string
function M.updated(pr)
	return utils.relative_time(pr.updated_on), "AtlasTextMuted"
end

---@param additions number
---@param deletions number
---@return string, table[]
function M.diff_stats(additions, deletions)
	if additions + deletions == 0 then
		return "", {}
	end

	local added = "+" .. tostring(additions)
	local text = added .. " -" .. tostring(deletions)

	return text,
		{
			{ start_col = 0, end_col = #added, hl_group = "AtlasTextPositive" },
			{ start_col = #added + 1, end_col = #text, hl_group = "AtlasLogError" },
		}
end

---@param status string|nil
---@return string, string
function M.status_icon(status)
	if status then
		return icons.get(status, "status")
	end

	return icons.get("inprogress", "status"), "AtlasTextMuted"
end

---@param pr PullRequest
---@return string, string
function M.review(pr)
	local status
	for _, reviewer in ipairs(pr.reviewers or {}) do
		if reviewer.decision == "changes_requested" then
			return M.status_icon("failed")
		elseif reviewer.decision == "approved" then
			-- The list response does not include the required approval count.
			status = "successful"
		end
	end
	return M.status_icon(status)
end

---@param pr PullRequest
---@param columns table[]
---@param opts table
---@return table
function M.pr_row(pr, columns, opts)
	local row = { _hl = {}, _item = { kind = "pr", id = pr.id, repo = pr.repo, pr = pr } }
	for _, column in ipairs(columns) do
		row[column.key], row._hl[column.key] = column.value(pr, opts)
	end
	return row
end

---@param opts table
---@param rows table[]
---@param columns table[]
---@return string[], table<integer, table>, table[]
function M.render(opts, rows, columns)
	return table_tree.render({
		width = opts.width,
		margin = 1,
		columns = columns,
		rows = rows,
		hide_columns = { "diff", "author", "created", "updated" },
		cell_hl = function(row, column)
			return row._hl and row._hl[column.key]
		end,
	})
end

return M
