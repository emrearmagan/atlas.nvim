local presentation = require("atlas.issues.ui.presentation")
local icons = require("atlas.ui.shared.icons")
local spinner = require("atlas.ui.components.spinner")
local table_tree = require("atlas.ui.components.table_tree")
local utils = require("atlas.ui.shared.utils")

local M = {}

local STAR_ICON, STAR_HIGHLIGHT = icons.get("star")

---@param parts string[]
---@return string
function M.join(parts)
	local present = {}
	for _, part in ipairs(parts) do
		if part ~= "" then
			table.insert(present, part)
		end
	end

	return table.concat(present, "  ")
end

---@param issue Issue
---@param prefix string|nil
---@param icon string
---@param icon_hl string|nil
---@param key string
---@param key_hl string|nil
---@param suffix { text: string, hl?: string }[]|nil
---@return string, table[]
function M.title(issue, prefix, icon, icon_hl, key, key_hl, suffix)
	local text = prefix or ""
	local spans = {}

	if icon ~= "" then
		table.insert(spans, { start_col = #text, end_col = #text + #icon, hl_group = icon_hl })
		text = text .. icon .. " "
	end

	if issue.is_starred then
		table.insert(spans, { start_col = #text, end_col = #text + #STAR_ICON, hl_group = STAR_HIGHLIGHT })
		text = text .. STAR_ICON .. " "
	end

	table.insert(spans, { start_col = #text, end_col = #text + #key, hl_group = key_hl or "AtlasTextMuted" })
	text = text .. key .. " "

	table.insert(spans, { start_col = #text, end_col = #text + #issue.title, hl_group = "Normal" })
	text = text .. issue.title

	for _, part in ipairs(suffix or {}) do
		if part.text ~= "" then
			text = text .. "  "
			table.insert(spans, { start_col = #text, end_col = #text + #part.text, hl_group = part.hl })
			text = text .. part.text
		end
	end

	return text, spans
end

---@param issue Issue
---@return string, string
function M.assignee(issue)
	local name = issue.assignee and presentation.person_name(issue.assignee)
	return icons.get("user") .. " " .. utils.shorten_name(name or "Unassigned", 20), presentation.person_hl(name)
end

---@param issue Issue
---@return string, string
function M.reporter(issue)
	local name = issue.reporter and presentation.person_name(issue.reporter)
	return icons.get("user") .. " " .. utils.shorten_name(name or "Unknown", 20), presentation.person_hl(name)
end

---@param issue Issue
---@param opts { reloading?: table<string, boolean> }
---@param hl string|nil
---@return string, string|nil
function M.status(issue, opts, hl)
	if opts.reloading and opts.reloading[issue.key] then
		return " " .. spinner.frame() .. " ", "AtlasTextMuted"
	end

	return " " .. (issue.status or "") .. " ", hl
end

---@param category IssueStatusCategory|nil
---@return string
function M.state_chip_hl(category)
	return category == "done" and "AtlasIssueClosedChip" or "AtlasIssueOpenChip"
end

---@param category IssueStatusCategory|nil
---@return string, string
function M.state_icon(category)
	if category == "done" then
		return icons.get("successful", "status"), "AtlasIssueClosed"
	end
	if category == "in_progress" then
		return icons.get("inprogress", "status"), "AtlasIssueOpen"
	end

	return icons.get("issue"), "AtlasIssueOpen"
end

---@param issue Issue
---@return string, string
function M.type_icon(issue)
	local icon, hl_group = icons.get("issue")
	if issue.icon then
		return issue.icon.icon, issue.icon.hl_group or hl_group
	end

	return icon, hl_group
end

---@param issue Issue
---@return string
function M.due_text(issue)
	local due = utils.format_date(issue.duedate)
	return due ~= "" and (icons.get("created") .. " " .. due) or ""
end

---@param issue Issue
---@param columns table[]
---@param opts table
---@param prefix string|nil
---@return table
function M.issue_row(issue, columns, opts, prefix)
	local row = { _hl = {}, _item = { kind = "issue", issue = issue } }
	for _, column in ipairs(columns) do
		row[column.key], row._hl[column.key] = column.value(issue, opts, prefix)
	end
	return row
end

---@param opts { width: integer, collapsed: table<string, boolean>|nil }
---@param rows table[]
---@param columns table[]
---@return string[], table<integer, table>, table[]
function M.render(opts, rows, columns)
	local collapsed = opts.collapsed or {}

	return table_tree.render({
		width = opts.width,
		margin = 1,
		columns = columns,
		rows = rows,
		hide_columns = { "reporter", "assignee", "created", "updated" },
		tree = {
			column_key = "name",
			indent = "",
			leaf_prefix = "",
			show_indicator = false,
			is_expanded = function(row)
				return collapsed[row._item.issue.key] ~= true
			end,
		},
		cell_hl = function(row, column)
			return row._hl and row._hl[column.key]
		end,
	})
end

return M
