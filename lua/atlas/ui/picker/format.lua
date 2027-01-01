local M = {}

local code_preview = require("atlas.ui.components.code_preview")
local icons = require("atlas.ui.shared.icons")
local issue_layout = require("atlas.issues.ui.layouts.utils")
local markdown = require("atlas.formats.markdown")
local utils = require("atlas.ui.shared.utils")

local pr_icons = { draft = "draft_pr", merged = "merged_pr", declined = "declined_pr" }

---@param items { name: string, username: string|nil }[]|nil
---@return string
local function names(items)
	return table.concat(
		vim.tbl_map(function(item)
			return item.username ~= "" and item.username or item.name
		end, items or {}),
		", "
	)
end

---@param title string
---@param fields string[][]
---@param description string|nil
---@return string[]
local function preview_lines(title, fields, description)
	local lines = { "# " .. title, "" }
	for _, field in ipairs(fields) do
		if field[2] and field[2] ~= "" then
			lines[#lines + 1] = string.format("**%s:** %s", field[1], field[2])
		end
	end

	if description then
		description = vim.trim((description:gsub("[%z\1-\8\11\12\14-\31\127]", "")))
		vim.list_extend(lines, { "", "## Description", "" })
		vim.list_extend(lines, vim.split(description ~= "" and description or "No description", "\n", { plain = true }))
	end
	return lines
end

---@param icon string
---@param icon_hl string
---@param ref string
---@param title string
---@param user { name: string, username: string|nil }|nil
---@param updated_at string|nil
---@return string, AtlasPickerChunk[]
local function item_row(icon, icon_hl, ref, title, user, updated_at)
	local details = "  " .. names({ user }) .. "  " .. utils.relative_time(updated_at)
	return icon .. " " .. ref .. " " .. title .. details,
		{
			{ icon .. " ", icon_hl },
			{ ref .. " ", "AtlasTextMuted" },
			{ title },
			{ details, "AtlasTextMuted" },
		}
end

---@param pr PullRequest
---@param with_repository boolean|nil Shows "owner/repo#12" instead of "#12", for results across repositories.
---@return string, AtlasPickerChunk[]
function M.pullrequest_item(pr, with_repository)
	local icon, icon_hl = icons.get(pr_icons[pr.state] or "pr")
	local ref = (pr.provider == "gitlab" and "!" or "#") .. pr.id
	if with_repository then
		ref = pr.repo_full_name .. ref
	end
	return item_row(icon, icon_hl, ref, pr.title, pr.author, pr.updated_on)
end

---@param issue Issue
---@return string, AtlasPickerChunk[]
function M.issue_item(issue)
	local icon, icon_hl = issue_layout.type_icon(issue)
	if issue.status_category == "done" then
		icon, icon_hl = issue_layout.state_icon(issue.status_category)
	end
	return item_row(icon, icon_hl, issue.key, issue.title, issue.reporter, issue.updated_at)
end

-- "lua/atlas/core/requests.lua", 3 -> "<icon> requests.lua:3  lua/atlas/core" with the folder muted.
---@param path string
---@param line integer|nil
---@return string, AtlasPickerChunk[]
function M.file(path, line)
	local name = vim.fs.basename(path)
	local icon, icon_hl = icons.file(name)

	icon = icon .. " "
	name = line and name .. ":" .. line or name
	local dir = vim.fs.dirname(path)
	dir = dir ~= "." and "  " .. dir or ""
	return icon .. name .. dir, { { icon, icon_hl }, { name, "Normal" }, { dir, "AtlasTextMuted" } }
end

---@param preview AtlasPickerPreview
---@param width integer
---@return AtlasPickerPreview
function M.markdown(preview, width)
	local content = markdown.parse(table.concat(preview.lines, "\n"), { width = width })
	return { title = preview.title, lines = content.lines, highlights = content.highlights }
end

---@param commit { hash: string, message: string, author: string, date: string }
---@return AtlasPickerPreview
function M.commit(commit)
	local lines = vim.split(commit.message:gsub("\r\n", "\n"), "\n", { plain = true })
	while #lines > 0 and vim.trim(lines[#lines]) == "" do
		table.remove(lines)
	end

	vim.list_extend(lines, {
		"",
		"Author: " .. commit.author,
		"Date: " .. utils.format_date(commit.date),
		"Commit: " .. commit.hash,
	})

	return { title = "Commit " .. commit.hash:sub(1, 8), lines = lines, filetype = "markdown" }
end

---@param lines string[]
---@param path string
---@return AtlasPickerPreview
function M.code(lines, path)
	local ok, highlights = pcall(code_preview.syntax_highlights, lines, { file_path = path })
	return { title = path, lines = lines, highlights = ok and highlights or {} }
end

---@param issue Issue
---@param details IssueDetails|nil
---@param width integer
---@param opts? { provider: string|nil, fields: string[][]|nil }
---@return AtlasPickerPreview
function M.issue(issue, details, width, opts)
	opts = opts or {}
	local status, author, extra = issue.status, issue.reporter, {}
	if opts.provider == "jira" and details then
		---@cast details JiraIssueDetails
		local jira_mapper = require("atlas.issues.providers.jira.api.mapper")
		status = details.status or status
		author = details.reporter or author
		extra[#extra + 1] = { "Priority", details.priority }
		for _, field in ipairs(jira_mapper.to_shown_fields(issue.key, details.custom_fields)) do
			if field.display ~= "section" then
				extra[#extra + 1] = { field.name, field.label }
			end
		end
	end

	local fields = {
		{ "Status", status },
		{ "Author", names({ author }) },
		{ "Assignees", details and names(details.assignees) or names({ issue.assignee }) },
		{ "Labels", details and names(details.labels) },
		{ "Milestone", details and details.milestone and details.milestone.title },
	}
	vim.list_extend(fields, extra)
	vim.list_extend(fields, opts.fields or {})
	local lines = preview_lines(issue.title, fields, details and details.description)
	return M.markdown({ title = issue.key, lines = lines }, width)
end

---@param pr PullRequest
---@param details PullRequestDetails|nil
---@param width integer
---@param opts? { fields: string[][]|nil }
---@return AtlasPickerPreview
function M.pullrequest(pr, details, width, opts)
	opts = opts or {}
	local status = pr.state .. "   updated " .. utils.relative_time(pr.updated_on)
	if pr.provider == "github" then
		---@cast pr GitHubPullRequest
		if pr.lines_added and pr.lines_removed then
			status = status .. string.format("   +%d -%d", pr.lines_added, pr.lines_removed)
		end
	end

	local fields = {
		{ "Status", status },
		{ "Repository", pr.repo_full_name },
		{ "Author", names({ pr.author }) },
		{ "Branches", pr.source.branch ~= "" and pr.source.branch .. " → " .. pr.destination.branch },
		{ "Reviewers", names(pr.reviewers) },
		{ "Assignees", details and names(details.assignees) },
		{ "Labels", details and names(details.labels) },
	}
	vim.list_extend(fields, opts.fields or {})
	local id = (pr.provider == "gitlab" and "!" or "#") .. pr.id
	local lines = preview_lines(pr.title, fields, details and details.description)
	return M.markdown({ title = id, lines = lines }, width)
end

return M
