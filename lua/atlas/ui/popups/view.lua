local border = require("atlas.ui.border")
local keymaps = require("atlas.core.keymaps")
local utils = require("atlas.ui.shared.utils")

local M = {}

---@param opts { title: [string, string|nil][], text?: string, highlights?: AtlasUIHighlight[], filetype?: string, width?: integer, height?: integer }
---@return integer buf
---@return integer win
function M.open(opts)
	local lines = vim.split((opts.text or ""):gsub("\r\n", "\n"), "\n")
	local buf = vim.api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	utils.apply_spans(buf, vim.api.nvim_create_namespace("atlas.view"), opts.highlights or {})
	vim.bo[buf].modifiable = false
	if opts.filetype then
		vim.bo[buf].filetype = opts.filetype
	end

	local title = vim.list_extend({ { " " } }, opts.title)
	table.insert(title, { " " })

	local content_width = 2
	for _, chunk in ipairs(title) do
		content_width = content_width + vim.fn.strdisplaywidth(chunk[1])
	end
	for _, line in ipairs(lines) do
		content_width = math.max(content_width, vim.fn.strdisplaywidth(line))
	end
	local width = opts.width or math.min(content_width, math.floor(vim.o.columns * 0.8))

	local rows = 0
	for _, line in ipairs(lines) do
		rows = rows + math.max(1, math.ceil(vim.fn.strdisplaywidth(line) / width))
	end
	local height = opts.height or math.min(rows, vim.o.lines - 6)

	local win = vim.api.nvim_open_win(buf, true, {
		relative = "editor",
		row = math.floor((vim.o.lines - height) / 2),
		col = math.floor((vim.o.columns - width) / 2),
		width = width,
		height = height,
		style = "minimal",
		border = border.get(),
		title = title,
	})
	vim.wo[win].wrap = true

	local close = keymaps.resolve("ui.close")
	for _, key in ipairs(close and close.key or {}) do
		vim.keymap.set("n", key, function()
			vim.api.nvim_win_close(win, true)
		end, { buffer = buf, nowait = true })
	end
	vim.api.nvim_create_autocmd("WinLeave", {
		buffer = buf,
		once = true,
		callback = function()
			pcall(vim.api.nvim_win_close, win, true)
		end,
	})

	return buf, win
end

return M
