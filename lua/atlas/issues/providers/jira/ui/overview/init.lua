local M = {}

local utils = require("atlas.ui.shared.utils")
local markdown = require("atlas.formats.markdown")
local help = require("atlas.ui.popups.help")
local keymaps = require("atlas.core.keymaps")
local box = require("atlas.ui.components.box")
local highlights = require("atlas.ui.highlights")
local icons = require("atlas.ui.shared.icons")
local image = require("atlas.ui.image")
local table_tree = require("atlas.ui.components.table_tree")
local view = require("atlas.ui.popups.view")
local mapper = require("atlas.issues.providers.jira.api.mapper")

local view_mode = "markdown"

---@param lines string[]
---@param spans table[]
---@param line_map table<integer, table>
---@param attachments JiraIssueAttachment[]
---@param width integer
local function render_attachments(lines, spans, line_map, attachments, width)
	if #attachments == 0 then
		return
	end

	local sorted = { unpack(attachments) }
	table.sort(sorted, function(a, b)
		return a.created_at > b.created_at
	end)

	local rows = {}
	for _, attachment in ipairs(sorted) do
		local icon, icon_hl = icons.file(attachment.filename)
		local author = attachment.author and attachment.author.name or "?"
		local initials = ""
		for word in author:gmatch("%S+") do
			if vim.fn.strchars(initials) < 2 then
				initials = initials .. vim.fn.strcharpart(word, 0, 1):upper()
			end
		end
		table.insert(rows, {
			name = icon .. " " .. attachment.filename,
			icon = icon,
			icon_hl = icon_hl,
			added = utils.relative_time(attachment.created_at),
			author = initials,
			author_hl = highlights.dynamic_for(author:lower()),
			attachment = attachment,
		})
	end

	local table_lines, table_map, table_spans = table_tree.render({
		width = math.max(10, width - 6),
		margin = 0,
		show_header = false,
		columns = {
			{ key = "name", name = "", can_grow = true },
			{ key = "added", name = "", can_grow = false },
			{ key = "author", name = "", can_grow = false },
		},
		rows = rows,
		cell_hl = function(row, column, context)
			if column.key == "author" then
				return row.author_hl
			elseif column.key ~= "name" then
				return "AtlasTextMuted"
			end
			local start_col = context.text:find(row.icon, 1, true)
			if start_col and row.icon_hl then
				return { { start_col = start_col - 1, end_col = start_col - 1 + #row.icon, hl_group = row.icon_hl } }
			end
		end,
	})

	table.insert(lines, "")
	utils.push(lines, spans, "Attachments", "AtlasColumnHeader", 1)
	utils.append_block(
		lines,
		spans,
		box.render({ { lines = table_lines, spans = table_spans, line_map = table_map } }, {
			width = width,
			padding_x = 1,
			line_map = line_map,
			line_offset = #lines,
		})
	)
end

---@param issue Issue
---@param details JiraIssueDetails
---@param lines string[]
---@param spans table[]
---@param line_map table<integer, table>
---@param width integer
local function render_sections(issue, details, lines, spans, line_map, width)
	for _, field in ipairs(mapper.to_shown_fields(issue.key, details.custom_fields)) do
		if field.display == "section" then
			table.insert(lines, "")
			utils.push(lines, spans, field.name, "AtlasColumnHeader", 1)
			local first = #lines
			utils.append_block(lines, spans, markdown.render(field.label, { width = width, padding = 1 }))
			for row = first, #lines do
				line_map[row] = { kind = "section", title = field.name, text = field.label }
			end
		end
	end
end

---@param issue Issue
---@param details IssueDetails|nil
---@param width integer
---@return string[], table[], table<integer, table>|nil
function M.render(issue, details, width)
	if details == nil then
		return {}, {}, {}
	end
	---@cast details JiraIssueDetails
	local lines = {}
	local spans = {}
	local content_width = math.max(1, width - 2)
	local raw_description = details.raw_description

	if view_mode == "raw" then
		local raw_text = type(raw_description) == "table" and vim.inspect(raw_description)
			or tostring(raw_description or "")
		for _, line in ipairs(vim.split(raw_text, "\n", { plain = true })) do
			table.insert(lines, line)
		end
	else
		local description = details.description or ""
		if description == "" then
			utils.push(lines, spans, "No description", "AtlasTextMuted")
		else
			local content = markdown.render(description, { width = width, padding = 1 })
			local line_map = {}
			for row = 1, #content.lines do
				line_map[row] = { kind = "description", title = "Description", text = description }
			end
			render_sections(issue, details, content.lines, content.highlights, line_map, width)
			render_attachments(content.lines, content.highlights, line_map, details.attachments, width)
			return content.lines, content.highlights, line_map
		end
	end

	local content = utils.wrap_content({ lines = lines, highlights = spans }, content_width, " ")
	local line_map = {}
	render_sections(issue, details, content.lines, content.highlights, line_map, width)
	render_attachments(content.lines, content.highlights, line_map, details.attachments, width)
	return content.lines, content.highlights, line_map
end

---@param issue Issue
---@param entry table|nil
function M.show_details(issue, entry)
	if entry and (entry.kind == "description" or entry.kind == "section") then
		view.open({ title = { { entry.title } }, text = entry.text, filetype = "markdown" })
		return
	end

	local attachment = entry and entry.attachment
	if not attachment then
		return
	end
	if vim.startswith(attachment.mime_type, "image/") then
		image.open(attachment.url, { provider = "jira", ref = issue.key })
		return
	end

	vim.ui.open(attachment.url)
end

---@param _issue Issue
---@param entry table
---@return boolean|nil
function M.open_in_browser(_issue, entry)
	if entry.attachment then
		vim.ui.open(entry.attachment.url)
		return true
	end
end

---@param buf integer
---@param refresh fun()
function M.activate(buf, refresh)
	local toggle = keymaps.resolve("ui.toggle_description_mode")
	if toggle then
		help.register("Detail", {
			{
				key = toggle.key,
				desc = toggle.desc,
				index = 10,
				opts = { silent = true, nowait = true },
				callback = function()
					view_mode = view_mode == "raw" and "markdown" or "raw"
					refresh()
				end,
			},
		}, { index = 2, buffer = buf })
	end
end

---@param buf integer
function M.deactivate(buf)
	local toggle = keymaps.resolve("ui.toggle_description_mode")
	if toggle then
		help.remove("Detail", { { key = toggle.key } }, { buffer = buf })
	end
end

return M
