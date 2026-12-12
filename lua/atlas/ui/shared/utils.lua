local markdown_highlights = require("atlas.formats.markdown.highlights")

local M = {
	window = {},
	buffer = {},
	tab = {},
}

---@alias AtlasUIHighlight { line: integer, start_col?: integer, end_col?: integer, hl_group?: string, line_hl_group?: string, url?: string }

---@param text string|nil
---@return number
function M.text_width(text)
	return vim.fn.strdisplaywidth(text or "")
end

---@param text string
---@param width integer
---@return string padded_text
---@return integer left_pad
function M.center_text(text, width)
	local content_width = vim.fn.strdisplaywidth(text)
	if content_width >= width then
		return text, 0
	end
	local left_pad = math.floor((width - content_width) / 2)
	return string.rep(" ", left_pad) .. text, left_pad
end

---@param text string
---@param width integer
---@return string
function M.pad_right(text, width)
	local w = M.text_width(text)
	if w >= width then
		return text
	end
	return text .. string.rep(" ", width - w)
end

---@param text string
---@param width integer
---@param align string|nil "left"|"center"|"right"
---@return string
function M.pad_aligned(text, width, align)
	local w = M.text_width(text)
	if w >= width then
		return text
	end

	local pad = width - w
	if align == "center" then
		local left = math.floor(pad / 2)
		local right = pad - left
		return string.rep(" ", left) .. text .. string.rep(" ", right)
	end

	if align == "right" then
		return string.rep(" ", pad) .. text
	end

	return M.pad_right(text, width)
end

-- Window

---@param win integer|nil
---@return boolean
function M.window.valid(win)
	return win ~= nil and vim.api.nvim_win_is_valid(win)
end

---@param win integer|nil
---@param buf integer|nil
---@return boolean
function M.window.has_buffer(win, buf)
	return M.window.valid(win) and vim.api.nvim_win_get_buf(win) == buf
end

---@param anchor integer
---@param split_cmd string
---@param buf integer
---@param apply_opts fun(win: integer)
---@return integer
function M.window.create(anchor, split_cmd, buf, apply_opts)
	local prev = vim.api.nvim_get_current_win()
	vim.api.nvim_set_current_win(anchor)
	vim.cmd(split_cmd)
	local win = vim.api.nvim_get_current_win()
	vim.api.nvim_win_set_buf(win, buf)
	apply_opts(win)
	if M.window.valid(prev) then
		vim.api.nvim_set_current_win(prev)
	end
	return win
end

-- Buffer

---@param buf integer|nil
---@return boolean
function M.buffer.valid(buf)
	return buf ~= nil and vim.api.nvim_buf_is_valid(buf)
end

---@param name string
---@param filetype string
---@return integer
function M.buffer.create(name, filetype)
	local buf = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_buf_set_name(buf, name)
	vim.api.nvim_set_option_value("buflisted", false, { buf = buf })
	vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
	vim.api.nvim_set_option_value("swapfile", false, { buf = buf })
	vim.api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
	vim.api.nvim_set_option_value("filetype", filetype, { buf = buf })
	pcall(vim.treesitter.stop, buf)
	vim.api.nvim_set_option_value("modifiable", false, { buf = buf })
	return buf
end

---@param buf integer|nil
function M.buffer.delete(buf)
	if M.buffer.valid(buf) then
		pcall(vim.api.nvim_buf_delete, buf, { force = true })
	end
end

---@param buf integer
---@param win integer
---@param text string
---@param header string[]|nil
function M.buffer.center_message(buf, win, text, header)
	if not M.buffer.valid(buf) or not M.window.valid(win) then
		return
	end
	local width = vim.api.nvim_win_get_width(win)
	local message = {}
	for _, line in ipairs(vim.split(text:gsub("\r\n", "\n"), "\n", { plain = true })) do
		local wrapped = M.wrap_line(line:gsub("%c", " "), width)
		vim.list_extend(message, wrapped)
	end
	local lines = header or {}
	local padding = math.max(0, math.floor((vim.api.nvim_win_get_height(win) - #lines - #message) / 2))
	for _ = 1, padding do
		lines[#lines + 1] = ""
	end
	for _, line in ipairs(message) do
		lines[#lines + 1] = M.center_text(line, width)
	end
	vim.bo[buf].modifiable = true
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
	vim.api.nvim_win_set_cursor(win, { 1, 0 })
	vim.api.nvim_win_call(win, function()
		vim.fn.winrestview({ topline = 1, leftcol = 0, skipcol = 0 })
	end)
end

---@param buf integer
function M.buffer.clear_first_line(buf)
	vim.bo[buf].readonly = false
	vim.bo[buf].modifiable = true
	-- Clear only the text, so marks on the first row stay.
	local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ""
	vim.api.nvim_buf_set_text(buf, 0, 0, 0, #line, { "" })
	vim.bo[buf].modifiable = false
	vim.bo[buf].modified = false
	vim.bo[buf].readonly = true
end

-- Tab

---@param tab integer|nil
---@return boolean
function M.tab.valid(tab)
	return tab ~= nil and vim.api.nvim_tabpage_is_valid(tab)
end

---@param lines string[]
---@param spans AtlasUIHighlight[]
---@param text string
---@param hl_group string|nil
---@param padding integer|nil
function M.push(lines, spans, text, hl_group, padding)
	local pad = padding or 0
	local prefix = pad > 0 and string.rep(" ", pad) or ""
	table.insert(lines, prefix .. text)
	if hl_group then
		table.insert(spans, {
			line = #lines - 1,
			start_col = pad,
			end_col = pad + #text,
			hl_group = hl_group,
		})
	end
end

---@param lines string[]
---@param spans AtlasUIHighlight[]
---@param block { lines: string[], highlights: AtlasUIHighlight[]|nil }
---@param padding integer|nil
function M.append_block(lines, spans, block, padding)
	local base = #lines
	local pad = padding or 0
	local prefix = string.rep(" ", pad)
	for _, line in ipairs(block.lines or {}) do
		table.insert(lines, prefix .. line)
	end
	for _, span in ipairs(block.highlights or {}) do
		table.insert(
			spans,
			vim.tbl_extend("force", span, {
				line = base + span.line,
				start_col = span.start_col and pad + span.start_col,
				end_col = span.end_col and pad + span.end_col,
			})
		)
	end
end

---@param buf integer
---@param ns integer
---@param spans AtlasUIHighlight[]
function M.apply_spans(buf, ns, spans)
	vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
	for _, span in ipairs(spans) do
		vim.api.nvim_buf_set_extmark(buf, ns, span.line, span.start_col or 0, {
			end_col = span.end_col,
			hl_group = span.hl_group,
			line_hl_group = span.line_hl_group,
			url = span.url,
			strict = false,
		})
	end
end

---Wrap display content, preserving highlights and prefixing each resulting row.
---@param content { lines: string[], highlights?: AtlasUIHighlight[] }
---@param width integer Content width, excluding the prefix.
---@param prefix string
---@return { lines: string[], highlights: AtlasUIHighlight[] }
function M.wrap_content(content, width, prefix)
	local lines, spans = {}, {}
	local highlights_by_line = {}

	for _, highlight in ipairs(content.highlights or {}) do
		local line = highlight.line + 1
		highlights_by_line[line] = highlights_by_line[line] or {}
		table.insert(highlights_by_line[line], highlight)
	end

	for index, source in ipairs(content.lines) do
		local rows, offsets = M.wrap_line(source, width)
		for row_index, row in ipairs(rows) do
			local offset = offsets[row_index]
			table.insert(lines, prefix .. row)

			if prefix ~= "" then
				table.insert(spans, {
					line = #lines - 1,
					start_col = 0,
					end_col = #prefix,
					hl_group = "AtlasTextMuted",
				})
			end

			for _, highlight in ipairs(highlights_by_line[index] or {}) do
				local start_col = math.max(0, highlight.start_col - offset)
				local end_col = math.min(highlight.end_col - offset, #row)
				if end_col > start_col then
					table.insert(
						spans,
						vim.tbl_extend("force", highlight, {
							line = #lines - 1,
							start_col = #prefix + start_col,
							end_col = #prefix + end_col,
						})
					)
				end
			end
		end
	end

	return { lines = lines, highlights = spans }
end

---@param win integer
---@return vim.api.keyset.extmark_details|nil
local function link_at_cursor(win)
	local buf = vim.api.nvim_win_get_buf(win)
	local row, col = unpack(vim.api.nvim_win_get_cursor(win))
	-- We pad most of our UI with a space, so on that padding use the first character after it.
	local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ""
	col = math.max(col, #line:match("^%s*"))

	local marks = vim.api.nvim_buf_get_extmarks(
		buf,
		-1,
		{ row - 1, col },
		{ row - 1, col },
		{ details = true, type = "highlight", overlap = true }
	)
	for _, mark in ipairs(marks) do
		if mark[4] and mark[4].url then
			return mark[4]
		end
	end
end

---@param win integer
---@return string|nil
function M.url_at_cursor(win)
	local link = link_at_cursor(win)
	return link and link.url
end

---@param win integer
---@return string|nil
function M.image_at_cursor(win)
	local link = link_at_cursor(win)
	if link and link.hl_group == markdown_highlights.groups.image then
		return link.url
	end
end

---Convert UTC date components to a Unix epoch without relying on the system timezone
---@param y integer @ year (e.g. 2026)
---@param m integer @ month 1-12
---@param d integer @ day 1-31
---@param hh integer
---@param mm integer
---@param ss integer
---@return integer
local function utc_epoch(y, m, d, hh, mm, ss)
	y = y - (m <= 2 and 1 or 0)
	local era = math.floor(y / 400)
	local yoe = y - era * 400
	local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
	local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
	local days = era * 146097 + doe - 719468
	return days * 86400 + hh * 3600 + mm * 60 + ss
end

function M.relative_time(iso)
	if type(iso) ~= "string" or iso == "" then
		return "-"
	end

	local y, mo, d, hh, mm, ss = iso:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)")
	if not y then
		return "-"
	end

	local then_epoch = utc_epoch(tonumber(y), tonumber(mo), tonumber(d), tonumber(hh), tonumber(mm), tonumber(ss))
	local sign, offset_hours, offset_minutes = iso:match("([+-])(%d%d):?(%d%d)$")
	if sign then
		local offset = (tonumber(offset_hours) * 60 + tonumber(offset_minutes)) * 60
		then_epoch = then_epoch - (sign == "+" and offset or -offset)
	end

	local delta = os.time() - then_epoch
	if delta < 0 then
		delta = 0
	end

	if delta < 5 then
		return "now"
	end
	if delta < 60 then
		return string.format("%ds", delta)
	end

	local minutes = math.floor(delta / 60)
	if minutes < 60 then
		return string.format("%dm", minutes)
	end

	local hours = math.floor(minutes / 60)
	if hours < 24 then
		return string.format("%dh", hours)
	end

	local days = math.floor(hours / 24)
	if days < 7 then
		return string.format("%dd", days)
	end

	local weeks = math.floor(days / 7)
	if weeks < 5 then
		return string.format("%dw", weeks)
	end

	local months = math.floor(days / 30)
	if months < 12 then
		return string.format("%dmo", months)
	end

	local years = math.floor(days / 365)
	return string.format("%dy", years)
end

---@param iso string|nil
---@return string
function M.relative_time_text(iso)
	local rel = M.relative_time(iso)
	if rel == "-" then
		return "-"
	end
	if rel == "now" then
		return "just now"
	end

	local n, unit = rel:match("^(%d+)(%a+)$")
	if n == nil or unit == nil then
		return rel
	end

	n = tonumber(n) or 0
	local labels = {
		s = "second",
		m = "minute",
		h = "hour",
		d = "day",
		w = "week",
		mo = "month",
		y = "year",
	}
	local base = labels[unit] or unit
	local suffix = n == 1 and "" or "s"
	return string.format("%d %s%s ago", n, base, suffix)
end

---@param iso string|nil
---@return string
function M.format_date(iso)
	if iso == nil or iso == "" then
		return ""
	end

	local ymd = iso:match("^(%d%d%d%d%-%d%d%-%d%d)")
	if ymd ~= nil then
		return ymd
	end

	return ""
end

---@param bytes number|string|nil
---@return string
function M.human_size(bytes)
	local n = tonumber(bytes) or 0
	if n < 0 then
		n = 0
	end

	local units = { "B", "KB", "MB", "GB", "TB" }
	local i = 1
	while n >= 1024 and i < #units do
		n = n / 1024
		i = i + 1
	end

	if i == 1 then
		return string.format("%d %s", math.floor(n), units[i])
	end

	return string.format("%.1f %s", n, units[i])
end

---@param seconds number|string|nil
---@return string
function M.human_duration(seconds)
	local total = tonumber(seconds)
	if total == nil then
		return ""
	end

	if total < 0 then
		total = 0
	end

	local minutes = math.floor(total / 60)
	if minutes < 60 then
		return string.format("%dm", minutes)
	end

	local hours = math.floor(minutes / 60)
	local rem_minutes = minutes % 60
	if hours < 24 then
		if rem_minutes == 0 then
			return string.format("%dh", hours)
		end
		return string.format("%dh %dm", hours, rem_minutes)
	end

	local days = math.floor(hours / 24)
	local rem_hours = hours % 24
	if rem_hours == 0 then
		return string.format("%dd", days)
	end
	return string.format("%dd %dh", days, rem_hours)
end

---@param list table
---@param value any
function M.insert_if(list, value)
	if value ~= nil then
		table.insert(list, value)
	end
end

---@param value any
---@return string
function M.encode_pretty_json(value)
	local ok, encoded = pcall(vim.json.encode, value, { indent = "  " })
	if ok and type(encoded) == "string" and encoded ~= "" then
		return encoded
	end

	local fallback_ok, fallback = pcall(vim.fn.json_encode, value)
	if fallback_ok and type(fallback) == "string" and fallback ~= "" then
		return fallback
	end

	return "{}"
end

---@param text string|nil
---@return string
function M.normalize_newlines(text)
	local value = tostring(text or ""):gsub("\r\n", "\n")
	return (value:gsub("\r", "\n"))
end

---@param text string|nil
---@return string[]
function M.sanitize_lines(text)
	if text == nil or text == "" then
		return { "-" }
	end

	local out = {}
	text = M.normalize_newlines(text)
	for line in (text .. "\n"):gmatch("(.-)\n") do
		table.insert(out, line)
	end

	return out
end

local strwidth = vim.fn.strdisplaywidth
local strcharpart = vim.fn.strcharpart
local strchars = vim.fn.strchars

---@param str string
---@param max_dw integer
---@param from_start? boolean
---@return string
function M.truncate(str, max_dw, from_start)
	if strwidth(str) <= max_dw then
		return str
	end
	if max_dw < 2 then
		return ""
	end
	local marker = ".."

	local nchars = strchars(str, true)
	local low, high = 0, nchars - 1
	local result = marker
	while low <= high do
		local count = math.floor((low + high) / 2)
		local start = from_start and (nchars - count) or 0
		local part = strcharpart(str, start, count, true)
		local candidate = from_start and (marker .. part) or (part .. marker)
		if strwidth(candidate) <= max_dw then
			result = candidate
			low = count + 1
		else
			high = count - 1
		end
	end
	return result
end

---@param name string|nil
---@param max_width integer
---@return string
function M.shorten_name(name, max_width)
	if name == nil then
		return ""
	end
	if strwidth(name) <= max_width then
		return name
	end
	local parts = vim.split(name, " ", { plain = true, trimempty = true })
	if #parts <= 1 then
		return M.truncate(name, max_width)
	end
	for i = #parts, 2, -1 do
		parts[i] = parts[i]:sub(1, 1) .. "."
		local candidate = table.concat(parts, " ")
		if strwidth(candidate) <= max_width then
			return candidate
		end
	end
	return M.truncate(table.concat(parts, " "), max_width)
end

---@param text string
---@param max_dw integer
---@return string[] lines
---@return integer[] offsets Zero-based byte offsets in the source.
function M.wrap_line(text, max_dw)
	if max_dw < 1 or strwidth(text) <= max_dw then
		return { text }, { 0 }
	end

	local result, offsets = {}, {}
	local remaining = text
	while remaining ~= "" do
		offsets[#result + 1] = #text - #remaining
		if strwidth(remaining) <= max_dw then
			result[#result + 1] = remaining
			break
		end

		local nchars = strchars(remaining, true)
		local cut = 1
		for i = 1, nchars - 1 do
			if strwidth(strcharpart(remaining, 0, i, true)) > max_dw then
				break
			end
			cut = i
		end

		local last_space = nil
		local half = math.max(1, math.floor(cut * 0.5))
		for i = cut, half, -1 do
			if strcharpart(remaining, i - 1, 1, true) == " " then
				last_space = i
				break
			end
		end

		if last_space then
			result[#result + 1] = strcharpart(remaining, 0, last_space - 1, true)
			remaining = strcharpart(remaining, last_space, nchars - last_space, true)
		else
			result[#result + 1] = strcharpart(remaining, 0, cut, true)
			remaining = strcharpart(remaining, cut, nchars - cut, true)
		end
	end

	return result, offsets
end

---@param text string|nil
---@return string
function M.strip_markup(text)
	local s = M.normalize_newlines(text)
	s = s:gsub("<!%-%-.-%-%->", "")
	-- Markdown links [text](url) → text
	s = s:gsub("%[([^%]]*)%]%(([^)]*)%)", "%1")
	return vim.trim(s)
end

---@param text string|nil
---@return string
function M.task_text(text)
	return (M.strip_markup(text):gsub("^%s*[-*+]?%s*%[[xX ]%]%s*", "", 1))
end

return M
