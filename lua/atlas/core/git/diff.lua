local diff_parser = require("atlas.core.git.diff_parser")
local git = require("atlas.core.git")
local request_scope = require("atlas.core.requests")

-- Use vim.diff on Neovim < 0.12.
---@diagnostic disable-next-line: deprecated
local vim_diff = vim.text and vim.text.diff or vim.diff

local M = {}

---@class AtlasDiffRange
---@field root string
---@field base_revision string
---@field head_revision string|nil Nil for the working tree.

---@alias AtlasDiffFileStatus "added"|"deleted"|"modified"|"renamed"|"copied"|"type_changed"|"conflicted"|"unchanged"

---@class AtlasDiffFile
---@field path string
---@field old_path string|nil
---@field status AtlasDiffFileStatus
---@field additions integer|nil
---@field deletions integer|nil
---@field binary boolean
---@field old_blob string
---@field new_blob string
---@field staged boolean|nil

local NULL_OID = string.rep("0", 40)

local statuses = {
	A = "added",
	D = "deleted",
	M = "modified",
	R = "renamed",
	C = "copied",
	T = "type_changed",
}

local function run(root, args, on_done)
	return git.run(args, { cwd = root, text = false }, function(result)
		if result.code ~= 0 then
			on_done(nil, vim.trim(result.stderr))
			return
		end

		on_done(result.stdout, nil)
	end)
end

---@param root string
---@param revision string
---@param path string
---@param on_done fun(content: string|nil, err: string|nil)
---@return { cancel: fun() }
function M.read(root, revision, path, on_done)
	-- TODO: Submodules point to commits, not file contents. Show their hashes instead.
	return run(root, { "cat-file", "blob", revision .. ":" .. path }, on_done)
end

---@param root string
---@param blob string A file's old_blob or new_blob. The null ID reads path from the working tree.
---@param path string
---@param on_done fun(content: string|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.read_blob(root, blob, path, on_done)
	if blob ~= NULL_OID then
		return run(root, { "cat-file", "blob", blob }, on_done)
	end

	local file = io.open(vim.fs.joinpath(root, path), "rb")
	local content = file and file:read("*a")
	if file then
		file:close()
	end
	if not content then
		on_done(nil, "Unable to read " .. path)
		return nil
	end
	on_done(content, nil)
	return nil
end

-- Returns changed lines between two revisions per file. Files without changes are left out.
-- for example: in greet.lua a line was added after line 1, and line 4 was replaced by line 5:
--   {
--     ["greet.lua"] = {
--       { old_start = 1, old_count = 0, new_start = 2, new_count = 1 },
--       { old_start = 4, old_count = 1, new_start = 5, new_count = 1 },
--     },
--   }
---@param root string
---@param base string|nil Nil compares the working tree against the head.
---@param head string|nil Nil compares against the working tree
---@param on_done fun(hunks: table<string, DiffHunk[]>|nil, err: string|nil)
---@param path string|nil Only this file, nil for all of them.
---@return { cancel: fun() }
function M.hunks(root, base, head, on_done, path)
	local args = {
		"-c",
		"core.quotePath=false",
		"diff",
		"-U0",
		"--histogram",
		"--no-indent-heuristic",
		"--no-renames",
		"--no-color",
		"--no-ext-diff",
		"--no-textconv",
	}
	-- The parser reads paths after a/ and b/, so pin them whatever the user's diff config says.
	if base then
		vim.list_extend(args, { "--src-prefix=a/", "--dst-prefix=b/", base })
	else
		-- Git only puts the working tree on the new side. -R swaps it to the old one, prefixes included.
		vim.list_extend(args, { "-R", "--src-prefix=b/", "--dst-prefix=a/" })
	end
	if head then
		args[#args + 1] = head
	end
	args[#args + 1] = "--"
	args[#args + 1] = path

	return run(root, args, function(output, err)
		if not output then
			on_done(nil, err)
			return
		end

		local hunks = {}
		for _, file in ipairs(diff_parser.parse(output)) do
			hunks[file.path] = file.hunks
		end
		on_done(hunks, nil)
	end)
end

-- Which lines differ between two versions of one file.
-- Only line 10 changed -> { { old_start = 10, old_count = 1, new_start = 10, new_count = 1 } }
---@param root string
---@param old string Blob ID or "<revision>:<path>".
---@param new string Blob ID or "<revision>:<path>".
---@param on_done fun(hunks: DiffHunk[]|nil, err: string|nil)
---@return { cancel: fun() }
function M.file_hunks(root, old, new, on_done)
	return run(root, {
		"diff",
		"-U0",
		"--histogram",
		"--no-indent-heuristic",
		"--no-color",
		"--no-ext-diff",
		"--no-textconv",
		old,
		new,
	}, function(output, err)
		if not output then
			on_done(nil, err)
			return
		end

		local file = diff_parser.parse(output)[1]
		on_done(file and file.hunks or {}, nil)
	end)
end

-- Paths can contain tabs or newlines, so Git separates them with NULs.
---@param output string
---@return fun(): string|nil
local function fields(output)
	local list = vim.split(output, "\0", { plain = true, trimempty = true })
	local index = 0
	return function()
		index = index + 1
		return list[index]
	end
end

---@param raw string
---@param numstat string
---@return AtlasDiffFile[]|nil, string|nil
local function parse_files(raw, numstat)
	---@type AtlasDiffFile[]
	local files = {}
	---@type table<string, AtlasDiffFile>
	local files_by_path = {}

	---@type table<string, boolean>
	local unmerged = {}

	local next_field = fields(raw)
	for line in next_field do
		local old_blob, new_blob, status = line:match("^:%d+ %d+ (%x+) (%x+) (%a)")
		local path, old_path = next_field(), nil
		if status == "R" or status == "C" then
			old_path, path = path, next_field()
		end
		if not old_blob or not path or not (statuses[status] or status == "U") then
			return nil, "Unable to read git diff output"
		end

		-- Conflicts are listed as U, and git diff lists them again as M against the working tree. Keep only that one.
		if status == "U" then
			unmerged[path] = true
		else
			local file = {
				path = path,
				old_path = old_path,
				status = statuses[status],
				binary = false,
				old_blob = old_blob,
				new_blob = new_blob,
			}
			files[#files + 1] = file
			files_by_path[path] = file
		end
	end

	for path in pairs(unmerged) do
		if files_by_path[path] then
			files_by_path[path].status = "conflicted"
		end
	end

	local next_stat = fields(numstat)
	for line in next_stat do
		local additions, deletions, path = line:match("^([^\t]+)\t([^\t]+)\t(.*)$")
		-- Renames put the old and new paths in the next two fields.
		if path == "" then
			next_stat()
			path = next_stat()
		end

		local file = files_by_path[path]
		if file then
			file.additions = tonumber(additions)
			file.deletions = tonumber(deletions)
			file.binary = additions == "-"
		elseif not unmerged[path] then
			return nil, "Unable to read git diff output"
		end
	end

	return files, nil
end

---@param root string
---@param requests AtlasRequestScope
---@param revisions string[] Passed to git diff, like { base, head } or { "--cached", base }.
---@param on_done fun(files: AtlasDiffFile[]|nil, err: string|nil)
local function changed_files(root, requests, revisions, on_done)
	local function diff(format, done)
		local args = {
			"diff",
			format,
			"-z",
			"--no-abbrev",
			"--find-renames",
			"--no-color",
			"--no-ext-diff",
			"--no-textconv",
		}
		vim.list_extend(args, revisions)
		args[#args + 1] = "--"
		return run(root, args, done)
	end

	requests.all({
		raw = function(done)
			return diff("--raw", done)
		end,
		numstat = function(done)
			return diff("--numstat", done)
		end,
	}, function(outputs, errors)
		local err = errors.raw or errors.numstat
		if err then
			on_done(nil, err)
			return
		end
		on_done(parse_files(outputs.raw, outputs.numstat))
	end)
end

---@param root string
---@param requests AtlasRequestScope
---@param on_done fun(files: AtlasDiffFile[]|nil, err: string|nil)
local function untracked_files(root, requests, on_done)
	requests.run(function(done)
		return run(root, { "ls-files", "--others", "--exclude-standard", "-z" }, done)
	end, function(output, err)
		if not output then
			on_done(nil, err)
			return
		end

		local files = {}
		for path in fields(output) do
			files[#files + 1] = {
				path = path,
				status = "added",
				binary = false,
				old_blob = NULL_OID,
				new_blob = NULL_OID,
			}
		end
		on_done(files, nil)
	end)
end

---@param root string
---@param base string
---@param head string|nil Nil compares against the working tree
---@param on_done fun(result: { range: AtlasDiffRange, files: AtlasDiffFile[] }|nil, err: string|nil)
---@return { cancel: fun() }
function M.load(root, base, head, on_done)
	local requests = request_scope.new()

	requests.run(function(done)
		if not head then
			done(base)
			return nil
		end
		return run(root, { "merge-base", base, head }, done)
	end, function(output, err)
		if not output then
			on_done(nil, err)
			return
		end

		local from = vim.trim(output)
		local starts = {
			changed = function(done)
				changed_files(root, requests, { from, head }, done)
			end,
		}
		if not head then
			starts.untracked = function(done)
				untracked_files(root, requests, done)
			end
		end

		requests.all(starts, function(values, errors)
			local _, files_err = next(errors)
			if files_err then
				on_done(nil, files_err)
				return
			end

			local files = vim.list_extend(values.changed, values.untracked or {})
			on_done({ range = { root = root, base_revision = from, head_revision = head }, files = files }, nil)
		end)
	end)

	return { cancel = requests.cancel }
end

---@param root string
---@param base string
---@param on_done fun(result: { range: AtlasDiffRange, files: AtlasDiffFile[] }|nil, err: string|nil)
---@return { cancel: fun() }
function M.load_status(root, base, on_done)
	local requests = request_scope.new()

	requests.all({
		staged = function(done)
			changed_files(root, requests, { "--cached", base }, done)
		end,
		unstaged = function(done)
			changed_files(root, requests, {}, done)
		end,
		untracked = function(done)
			untracked_files(root, requests, done)
		end,
	}, function(values, errors)
		local _, files_err = next(errors)
		if files_err then
			on_done(nil, files_err)
			return
		end

		local files = vim.list_extend(values.unstaged, values.untracked)
		for _, file in ipairs(values.staged) do
			file.staged = true
			files[#files + 1] = file
		end
		on_done({ range = { root = root, base_revision = base }, files = files }, nil)
	end)

	return { cancel = requests.cancel }
end

---@param root string
---@param revision string|nil Nil lists the index.
---@param on_done fun(files: AtlasDiffFile[]|nil, err: string|nil)
---@return { cancel: fun() }
function M.list_files(root, revision, on_done)
	local args = revision and { "ls-tree", "-r", "-z", revision } or { "ls-files", "--stage", "-z" }
	return run(root, args, function(output, err)
		if not output then
			on_done(nil, err)
			return
		end

		local files = {}
		for line in fields(output) do
			-- ls-tree prints "<mode> <type> <id>", ls-files "<mode> <id> <stage>".
			local info, path = line:match("^([^\t]+)\t(.*)$")
			local mode, blob = (info or ""):match(revision and "^(%d+) %a+ (%x+)$" or "^(%d+) (%x+) 0$")
			-- Submodules point to commits, not files.
			if blob and mode ~= "160000" then
				files[#files + 1] =
					{ path = path, status = "unchanged", binary = false, old_blob = blob, new_blob = blob }
			end
		end
		on_done(files, nil)
	end)
end

-- Find where a line lands on the other side of the diff.
---@param hunks DiffHunk[]
---@param side "LEFT"|"RIGHT"
---@param line integer
---@return integer, DiffHunk|nil
function M.map_line(hunks, side, line)
	local offset = 0

	for _, hunk in ipairs(hunks) do
		local start, count, other_start, other_count = hunk.old_start, hunk.old_count, hunk.new_start, hunk.new_count
		if side == "RIGHT" then
			start, count, other_start, other_count = other_start, other_count, start, count
		end

		if line < start or (count == 0 and line == start) then
			break
		end

		if count > 0 and line < start + count then
			local relative = other_count > 0 and math.min(line - start, other_count - 1) or 0
			return other_start + relative, hunk
		end

		offset = offset + other_count - count
	end

	return line + offset
end

---@param hunks DiffHunk[]
---@param side "LEFT"|"RIGHT"
---@param start_line integer
---@param end_line integer
---@return integer|nil start_line
---@return integer|nil end_line
function M.map_range(hunks, side, start_line, end_line)
	for _, hunk in ipairs(hunks) do
		local start, count = hunk.old_start, hunk.old_count
		if side == "RIGHT" then
			start, count = hunk.new_start, hunk.new_count
		end
		local changed = count > 0 and start <= end_line and start + count > start_line
		local inserted = count == 0 and start >= start_line and start < end_line
		if changed or inserted then
			return nil, nil
		end
	end
	return (M.map_line(hunks, side, start_line)), (M.map_line(hunks, side, end_line))
end

---@param hunks DiffHunk[]
---@param pane integer
---@param line integer
---@return integer
function M.display_line(hunks, pane, line)
	local row = line
	-- Filler rows make different line numbers line up across the panes.
	for _, hunk in ipairs(hunks) do
		local start, count, other_count = hunk.old_start, hunk.old_count, hunk.new_count
		if pane ~= 1 then
			start, count, other_count = hunk.new_start, hunk.new_count, hunk.old_count
		end
		if line < start + count or (count == 0 and line == start) then
			break
		end
		row = row + math.max(0, other_count - count)
	end
	return row
end

---@param indices integer[][]
---@return DiffHunk[]
local function named(indices)
	return vim.tbl_map(function(hunk)
		return { old_start = hunk[1], old_count = hunk[2], new_start = hunk[3], new_count = hunk[4] }
	end, indices)
end

---@param old string
---@param new string
---@return DiffHunk[] hunks, DiffHunk[] split_hunks
function M.compute(old, new)
	local hunks = vim_diff(old, new, { result_type = "indices", algorithm = "histogram" })
	---@cast hunks integer[][]

	local flags = {}
	for _, option in ipairs(vim.opt.diffopt:get()) do
		flags[option] = true
	end

	local options = {
		result_type = "indices",
		algorithm = vim.o.diffopt:match("algorithm:([^,]+)") or "myers",
		linematch = tonumber(vim.o.diffopt:match("linematch:(%d+)")),
		indent_heuristic = flags["indent-heuristic"],
		ignore_whitespace = flags.iwhiteall,
		ignore_whitespace_change = flags.iwhite,
		ignore_whitespace_change_at_eol = flags.iwhiteeol,
		ignore_blank_lines = flags.iblank,
	}

	local text = { old = old, new = new }
	for side, content in pairs(text) do
		-- Native diff compares buffer lines with a final newline.
		if content ~= "" and content:sub(-1) ~= "\n" then
			content = content .. "\n"
		end
		if flags.icase then
			content = vim.fn.tolower(content)
		end
		text[side] = content
	end

	-- This follows Neovim's built-in diff, not a custom diffexpr.
	local split_hunks = vim_diff(text.old, text.new, options)
	---@cast split_hunks integer[][]
	return named(hunks), named(split_hunks)
end

---@param old string
---@param new string
---@return DiffHunkLines[]
function M.hunk_lines(old, new)
	local patch = vim_diff(old, new, { ctxlen = 3, algorithm = "histogram" })
	---@cast patch string
	local file = diff_parser.parse(patch)[1]
	return file and file.hunks or {}
end

return M
