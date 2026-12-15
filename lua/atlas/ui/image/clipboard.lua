local M = {}

local IMAGE_EXTENSIONS = { png = true, jpg = true, jpeg = true, gif = true, webp = true }

---@param extension string
---@return string
local function temp_path(extension)
	return vim.fn.fnamemodify(vim.fn.tempname(), ":h") .. os.date("/image-%Y%m%d-%H%M%S.") .. extension
end

---@return string|nil
local function copied_file()
	if vim.uv.os_uname().sysname ~= "Darwin" then
		return nil
	end
	local result = vim.system({ "osascript", "-e", "POSIX path of (the clipboard as «class furl»)" }, { text = true })
		:wait()
	local path = result.code == 0 and vim.trim(result.stdout) or nil
	return path and vim.uv.fs_stat(path) and path or nil
end

---@param cmd string[]
---@return boolean
local function run(cmd)
	return vim.fn.executable(cmd[1]) == 1 and vim.system(cmd):wait().code == 0
end

-- The clipboard commands follow opencode.nvim:
-- https://github.com/sudo-tee/opencode.nvim/blob/main/lua/opencode/image_handler.lua
---@param path string
---@return boolean
local function mac(path)
	return run({
		"osascript",
		"-e",
		'set imageData to the clipboard as "PNGf"',
		"-e",
		string.format('set fileRef to open for access POSIX file "%s" with write permission', path),
		"-e",
		"set eof fileRef to 0",
		"-e",
		"write imageData to fileRef",
		"-e",
		"close access fileRef",
	})
end

---@param path string
---@return boolean
local function windows(path)
	return run({
		"powershell.exe",
		"-STA",
		"-command",
		string.format(
			"$img = Get-Clipboard -Format Image; if ($img) { $img.Save('%s', [System.Drawing.Imaging.ImageFormat]::Png) } else { exit 1 }",
			path
		),
	})
end

---@param path string
---@return boolean
local function wsl(path)
	local result = vim.system({ "wslpath", "-w", path }, { text = true }):wait()
	return windows(result.code == 0 and vim.trim(result.stdout) or path)
end

---@param path string
---@return boolean
local function linux(path)
	local file = vim.fn.shellescape(path)
	return run({
		"sh",
		"-c",
		string.format("wl-paste -t image/png > %s || xclip -selection clipboard -t image/png -o > %s", file, file),
	})
end

---@param path string
---@return boolean
local function save_clipboard(path)
	if vim.fn.has("mac") == 1 then
		return mac(path)
	elseif vim.fn.has("win32") == 1 then
		return windows(path)
	elseif vim.fn.has("wsl") == 1 then
		return wsl(path)
	end

	return linux(path)
end

---@param file string
---@return string|nil
function M.copy_image(file)
	local extension = vim.fn.fnamemodify(file, ":e"):lower()
	local copy = temp_path(extension)
	return IMAGE_EXTENSIONS[extension] and vim.uv.fs_copyfile(file, copy) and copy or nil
end

---@return string|nil
function M.save_image()
	local file = copied_file()
	if file then
		return M.copy_image(file)
	end

	local copied_path = M.copy_image(vim.fs.normalize(vim.trim(vim.fn.getreg("+"))))
	if copied_path then
		return copied_path
	end

	local path = temp_path("png")
	if save_clipboard(path) and vim.fn.getfsize(path) > 0 then
		return path
	end
	os.remove(path)
	return nil
end

return M
