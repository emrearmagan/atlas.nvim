local M = {}

local from_markdown = require("atlas.formats.adf.from_markdown")
local picker = require("atlas.ui.picker")
local popup_editor = require("atlas.ui.popups.editor")
local icons = require("atlas.ui.shared.icons")
local utils = require("atlas.ui.shared.utils")
local service = require("atlas.providers.jira.client")

---@param field JiraField
---@return string
function M.label(field)
	return field.name .. (field.required and "*" or "")
end

---@param field JiraField
---@param input any
---@return JiraFieldValue|nil
function M.parse(field, input)
	local list = type(input) == "table" and input or { input }
	if field.kind == "select" or field.kind == "multi_select" then
		local names, ids = {}, {}
		for _, name in ipairs(list) do
			for _, option in ipairs(field.options) do
				if option.name:lower() == tostring(name):lower() then
					table.insert(names, option.name)
					table.insert(ids, { id = option.id })
				end
			end
		end

		if #ids == 0 or #ids ~= #list or (field.kind == "select" and #ids > 1) then
			return nil
		end
		return { label = table.concat(names, ", "), value = field.kind == "select" and ids[1] or ids }
	elseif field.kind == "labels" then
		return #list > 0 and { label = table.concat(list, ", "), value = list } or nil
	elseif field.kind == "number" then
		local number = tonumber(input)
		return number and { label = tostring(number), value = number } or nil
	elseif field.kind == "date" then
		local date = tostring(input)
		return date:match("^%d%d%d%d%-%d%d%-%d%d$") and { label = date, value = date } or nil
	elseif field.kind == "paragraph" then
		local text = tostring(input)
		return { label = text, value = service.is_server() and text or from_markdown.to_adf(text) }
	elseif field.kind == "sprint" then
		return nil
	end
	return { label = tostring(input), value = input }
end

---@param field JiraField
---@return string, string|nil
function M.display(field)
	local current = field.value
	if current and field.id == "priority" then
		local icon, hl = icons.get(current.label, "priority")
		return icon .. " " .. current.label, hl
	elseif current and field.kind == "paragraph" then
		local lines = vim.split(current.label, "\n")
		return lines[1] .. (#lines > 1 and " …" or ""), nil
	elseif current then
		return current.label, nil
	end
	return "None", field.required and "AtlasTextWarning" or "AtlasTextMuted"
end

---@param field JiraField
---@param on_set fun(value: JiraFieldValue|nil)
---@param on_error fun(err: string)
function M.edit(field, on_set, on_error)
	local current = field.value
	if field.kind == "select" or field.kind == "sprint" then
		local none = { id = "", name = "None" }
		picker.select({
			title = field.name,
			items = vim.list_extend({ none }, field.options),
			format_item = function(option)
				if field.id ~= "priority" or option == none then
					return option.name
				end
				local icon, hl = icons.get(option.name, "priority")
				return icon .. " " .. option.name, { { icon .. " ", hl }, { option.name } }
			end,
			on_select = function(option)
				if option == none then
					on_set(nil)
				elseif option then
					local value = field.kind == "sprint" and tonumber(option.id) or { id = option.id }
					on_set({ label = option.name, value = value })
				end
			end,
		})
	elseif field.kind == "multi_select" then
		local options = {}
		for _, option in ipairs(field.options) do
			options[option.id] = option
		end
		local current_ids = {}
		local selected_options = {}
		for _, value in ipairs(current and current.value or {}) do
			table.insert(current_ids, value.id)
			table.insert(selected_options, options[value.id] or { id = value.id, name = value.id })
		end
		table.sort(current_ids)
		picker.multi_select({
			title = field.name,
			items = field.options,
			selected = selected_options,
			key = function(option)
				return option.id
			end,
			format_item = function(option)
				return option.name
			end,
			on_done = function(selected)
				local selected_ids = vim.tbl_map(function(option)
					return option.id
				end, selected)
				table.sort(selected_ids)
				if vim.deep_equal(selected_ids, current_ids) then
					return
				end
				local names = vim.tbl_map(function(option)
					return option.name
				end, selected)
				local ids = vim.tbl_map(function(option)
					return { id = option.id }
				end, selected)
				on_set(#selected > 0 and { label = table.concat(names, ", "), value = ids } or nil)
			end,
		})
	elseif field.kind == "paragraph" then
		popup_editor.open({
			key = "jira-field-" .. field.id,
			title = " " .. field.name .. " ",
			initial_text = current and current.label,
			width_ratio = 0.7,
			height_ratio = 0.5,
			on_save = function(text)
				text = vim.trim(text)
				on_set(text ~= "" and M.parse(field, text) or nil)
			end,
		})
	else
		local prompt = field.name .. (field.kind == "date" and " (YYYY-MM-DD)" or "") .. ": "
		vim.ui.input({ prompt = prompt, default = current and current.label }, function(input)
			input = input and vim.trim(input)
			if input == nil then
				return
			elseif input == "" then
				on_set(nil)
				return
			end

			local value =
				M.parse(field, field.kind == "labels" and vim.split(input, "[,%s]+", { trimempty = true }) or input)
			if value then
				on_set(value)
			else
				on_error("Invalid format")
			end
		end)
	end
end

---@param fields table<string, JiraField>
---@return JiraField[]
function M.sorted(fields)
	local sorted = vim.tbl_values(fields)
	table.sort(sorted, function(a, b)
		if a.required ~= b.required then
			return a.required
		end
		return a.name < b.name
	end)
	return sorted
end

---@param fields table<string, JiraField>
---@param on_select fun(field: JiraField)
function M.select(fields, on_select)
	local sorted = M.sorted(fields)
	local name_width = 0
	for _, field in ipairs(sorted) do
		name_width = math.max(name_width, vim.fn.strdisplaywidth(M.label(field)))
	end

	picker.select({
		title = "Fields",
		items = sorted,
		format_item = function(field)
			local name = utils.pad_right(M.label(field), name_width) .. "  "
			local value, hl = M.display(field)
			return name .. value, { { name }, { value, hl } }
		end,
		on_select = function(field)
			if field then
				on_select(field)
			end
		end,
	})
end

return M
