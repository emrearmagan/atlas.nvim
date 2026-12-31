local diff = require("atlas.core.git.diff")
local git = require("atlas.core.git")
local notify = require("atlas.core.notify")
local providers = require("atlas.providers")
local request_scope = require("atlas.core.requests")
local storage = require("atlas.core.storage")

local M = {}

---@type AtlasNoteType[]
M.types = { "issue", "suggestion", "note", "praise" }

---@alias AtlasNoteType "issue"|"suggestion"|"note"|"praise"

---@class AtlasNoteInput
---@field file_path string
---@field commit string
---@field start_line integer|nil Nil for a file note.
---@field end_line integer|nil
---@field body string
---@field type AtlasNoteType|nil
---@field context { start_line: integer, lines: string[] }|nil

---@class AtlasNote
---@field id string
---@field file_path string
---@field commit string
---@field start_line integer|nil Nil for a file note.
---@field end_line integer|nil
---@field body string
---@field type AtlasNoteType
---@field resolved boolean
---@field created_at string
---@field updated_at string|nil
---@field context { start_line: integer, lines: string[] }|nil

---@class AtlasNotePatch
---@field body string|nil
---@field type AtlasNoteType|nil
---@field resolved boolean|nil

---@class AtlasNotesDocument
---@field target AtlasStorageTarget
---@field notes AtlasNote[]

---@class AtlasNotePosition
---@field start_line integer|nil
---@field end_line integer|nil
---@field outdated boolean

---@param value any
---@return string
local function text(value)
	return vim.trim(tostring(value or ""))
end

---@param note AtlasNote
---@param hunks DiffHunk[] Changes from the note's commit to the current file.
---@return AtlasNotePosition
local function position(note, hunks)
	if not note.start_line then
		return { outdated = false }
	end
	local start_line, end_line = diff.map_range(hunks, "LEFT", note.start_line, note.end_line)
	if not start_line or not end_line then
		local line = math.max(1, (diff.map_line(hunks, "LEFT", note.start_line)))
		return { start_line = line, end_line = line, outdated = true }
	end
	return { start_line = start_line, end_line = end_line, outdated = false }
end

---@param root string
---@param head string|nil Nil for the working tree.
---@param items AtlasNote[]
---@param on_done fun(positions: table<string, AtlasNotePosition>)
---@param path string|nil Only diff this file, when all items are on it.
---@return { cancel: fun() }
function M.locate(root, head, items, on_done, path)
	local requests = request_scope.new()
	local starts = {}
	for _, note in ipairs(items) do
		if note.start_line and note.commit ~= head and not starts[note.commit] then
			starts[note.commit] = function(done)
				return diff.hunks(root, note.commit, head, done, path)
			end
		end
	end

	requests.all(starts, function(hunks)
		local positions = {}
		for _, note in ipairs(items) do
			local changes = (not note.start_line or note.commit == head) and {} or hunks[note.commit]
			positions[note.id] = changes and position(note, changes[note.file_path] or {})
				or { start_line = note.start_line, end_line = note.end_line, outdated = true }
		end
		on_done(positions)
	end)
	return { cancel = requests.cancel }
end

---@param value any
---@return string|nil, string|nil
local function normalize_file_path(value)
	local path = text(value):gsub("\\", "/"):gsub("^%./", "")
	if path == "" or path:sub(1, 1) == "/" or path:match("^%a:/") then
		return nil, "Note file paths must be relative to the repository"
	end
	for segment in path:gmatch("[^/]+") do
		if segment == ".." then
			return nil, "Note file paths cannot contain .."
		end
	end
	return path, nil
end

---@param value any
---@return AtlasNoteType|nil, string|nil
local function normalize_type(value)
	local note_type = text(value)
	if note_type == "" then
		note_type = "note"
	end
	note_type = note_type:lower()
	if not vim.tbl_contains(M.types, note_type) then
		return nil, "Note type must be issue, suggestion, note, or praise"
	end
	---@cast note_type AtlasNoteType
	return note_type, nil
end

---@param value table
---@return AtlasNote|nil, string|nil
local function normalize_note(value)
	if type(value) ~= "table" then
		return nil, "Note must be an object"
	end
	local file_path, path_error = normalize_file_path(value.file_path)
	if not file_path then
		return nil, path_error
	end
	local commit = text(value.commit)
	if not commit:match("^%x+$") then
		return nil, "Note commit must be a commit hash"
	end
	local start_line, end_line = tonumber(value.start_line), tonumber(value.end_line)
	if value.start_line ~= nil or value.end_line ~= nil then
		if not start_line or start_line < 1 or start_line % 1 ~= 0 then
			return nil, "Start line must be a positive integer"
		end
		if not end_line or end_line < start_line or end_line % 1 ~= 0 then
			return nil, "End line must be an integer from the start line on"
		end
	end
	local context = value.context
	if context ~= nil then
		if not start_line then
			return nil, "File notes cannot have source context"
		end
		local context_start = type(context) == "table" and tonumber(context.start_line)
		if not context_start or context_start < 1 or context_start % 1 ~= 0 then
			return nil, "Invalid note context"
		end
		if not vim.islist(context.lines) or #context.lines == 0 then
			return nil, "Invalid note context"
		end
		for _, line in ipairs(context.lines) do
			if type(line) ~= "string" then
				return nil, "Invalid note context"
			end
		end
		context = { start_line = context_start, lines = context.lines }
	end
	if type(value.body) ~= "string" or text(value.body) == "" then
		return nil, "Note body cannot be empty"
	end
	local note_type, type_error = normalize_type(value.type)
	if not note_type then
		return nil, type_error
	end
	local id = text(value.id)
	local created_at = text(value.created_at)
	local updated_at = text(value.updated_at)
	if id == "" or created_at == "" then
		return nil, "Stored note is missing its id or timestamp"
	end
	return {
		id = id,
		file_path = file_path,
		commit = commit,
		start_line = start_line,
		end_line = end_line,
		body = value.body,
		type = note_type,
		resolved = value.resolved == true,
		created_at = created_at,
		updated_at = updated_at ~= "" and updated_at or nil,
		context = context,
	},
		nil
end

---@param value any
---@param expected AtlasStorageTarget|nil
---@return AtlasNotesDocument|nil, string|nil
local function normalize_document(value, expected)
	if type(value) ~= "table" or type(value.notes) ~= "table" or not vim.islist(value.notes) then
		return nil, "Invalid notes document"
	end
	local target, target_error = storage.parse(type(value.target) == "table" and value.target.ref or "")
	if not target then
		return nil, target_error
	end
	if expected and target.ref ~= expected.ref then
		return nil, "Notes document belongs to another target"
	end
	local items = {}
	for _, value_note in ipairs(value.notes) do
		local note, note_error = normalize_note(value_note)
		if not note then
			return nil, note_error
		end
		table.insert(items, note)
	end
	return {
		target = target,
		notes = items,
	}, nil
end

---@param pr PullRequest
---@return AtlasStorageTarget|nil, string|nil
local function pr_target(pr)
	return storage.target({
		host = pr.link.html:match("^https?://([^/?#]+)"),
		repo_full_name = pr.repo_full_name,
		kind = "pr",
		id = pr.id,
	})
end

---@param target AtlasStorageTarget
---@return string
local function document_path(target)
	return vim.fs.joinpath(storage.dir(target), "notes.json")
end

---@return string[]
local function document_paths()
	return vim.list_extend(
		vim.fn.globpath(storage.root(), "**/pr-*/notes.json", false, true),
		vim.fn.globpath(storage.root(), "**/branch-*/notes.json", false, true)
	)
end

---@param target AtlasStorageTarget
---@return AtlasNotesDocument|nil, string|nil
local function load_document(target)
	local value, read_error = storage.read(document_path(target))
	if read_error then
		return nil, read_error
	end
	if not value then
		return { target = target, notes = {} }, nil
	end
	return normalize_document(value, target)
end

---@param target AtlasStorageTarget
---@param mutate fun(document: AtlasNotesDocument): any, string|nil
---@return any, string|nil
local function change(target, mutate)
	local document, read_error = load_document(target)
	if not document then
		return nil, read_error
	end
	local result, mutation_error = mutate(document)
	if mutation_error then
		return nil, mutation_error
	end
	local write_error
	if #document.notes == 0 then
		write_error = storage.delete(document_path(target))
	else
		write_error = storage.write(document_path(target), document)
	end
	if write_error then
		return nil, write_error
	end
	return result, nil
end

---@param value string
---@return AtlasStorageTarget|nil, string|nil
function M.resolve_target(value)
	local parsed = storage.parse(value)
	if parsed then
		return parsed
	end

	local target, err = providers.resolve(value)
	if not target or target.entity ~= "pr" then
		return nil, err or "Expected a pull request URL or canonical reference"
	end
	return storage.target({ host = target.host, repo_full_name = target.repo_full_name, kind = "pr", id = target.id })
end

---@param target AtlasStorageTarget
---@return string
function M.target_label(target)
	if target.kind == "branch" then
		return string.format("%s %s", target.repo_full_name, target.id)
	end
	return string.format("%s#%s", target.repo_full_name, target.id)
end

---@return AtlasNotesDocument[]|nil, string|nil
function M.documents()
	local documents = {}
	for _, path in ipairs(document_paths()) do
		local value, read_error = storage.read(path)
		if read_error then
			return nil, read_error
		end
		local document, document_error = normalize_document(value)
		if not document then
			return nil, document_error
		end
		table.insert(documents, document)
	end
	table.sort(documents, function(left, right)
		return left.target.ref < right.target.ref
	end)
	return documents, nil
end

---@param arglead string
---@param args string[]|nil
---@return string[]
function M.complete(arglead, args)
	if args and #args > 1 then
		return {}
	end
	local options = {}
	for _, document in ipairs(M.documents() or {}) do
		local ref = document.target.ref
		if ref:find(arglead, 1, true) == 1 then
			options[#options + 1] = ref
		end
	end
	return options
end

---@param target AtlasStorageTarget
---@return AtlasNote[]|nil, string|nil
function M.list(target)
	local document, read_error = load_document(target)
	return document and document.notes or nil, read_error
end

---@param target AtlasStorageTarget|nil
---@param target_error string|nil
---@return { target: AtlasStorageTarget, items: AtlasNote[] }|nil, string|nil
local function load(target, target_error)
	if not target then
		return nil, target_error
	end
	local items, read_error = M.list(target)
	if not items then
		return nil, read_error
	end
	return { target = target, items = items }, nil
end

---@param pr PullRequest
---@return { target: AtlasStorageTarget, items: AtlasNote[] }|nil, string|nil
function M.for_pull_request(pr)
	return load(pr_target(pr))
end

---@class AtlasNotesRepository
---@field host string
---@field repo_full_name string
---@field provider AtlasProviderId|nil Nil without a supported remote.

---@type table<string, AtlasNotesRepository>
local repositories = {}

-- Without a supported remote, notes go to local/<repo>-<hash>, named after the main repo folder.
-- The hash is of its .git path, so two repos with the same name stay apart and worktrees share notes.
---@param root string|nil
---@param on_done fun(repository: AtlasNotesRepository|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.repository(root, on_done)
	root = root or git.default_cwd()
	if repositories[root] then
		on_done(repositories[root])
		return nil
	end

	---@param repository AtlasNotesRepository
	local function save(repository)
		repositories[root] = repository
		on_done(repository)
	end

	local requests = request_scope.new()
	requests.run(function(done)
		return git.local_repository(root, done)
	end, function(found, err)
		if found then
			save(found)
			return
		end
		requests.run(function(done)
			return git.run(
				{ "-C", root, "rev-parse", "--path-format=absolute", "--git-common-dir" },
				{ text = true },
				done
			)
		end, function(res)
			local dir = res.code == 0 and vim.trim(res.stdout or "") or ""
			if dir == "" then
				on_done(nil, err)
				return
			end
			local name = vim.fs.basename(dir) == ".git" and vim.fs.basename(vim.fs.dirname(dir)) or vim.fs.basename(dir)
			name = name:gsub("%.git$", ""):gsub("[^%w_-]", "-")
			save({ host = "local", repo_full_name = name .. "-" .. vim.fn.sha256(dir):sub(1, 8) })
		end)
	end)
	return { cancel = requests.cancel }
end

---@param repository AtlasNotesRepository
---@param branch string
---@return { target: AtlasStorageTarget, items: AtlasNote[] }|nil, string|nil
function M.for_branch(repository, branch)
	return load(storage.target({
		host = repository.host,
		repo_full_name = repository.repo_full_name,
		kind = "branch",
		id = branch,
	}))
end

---@param opts { target: string } | { branch: string, repository: string|nil, cwd: string|nil }
---@param on_done fun(target: AtlasStorageTarget|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.find_target(opts, on_done)
	if not opts.branch then
		if not opts.target then
			on_done(nil, "Pass a target or a branch")
			return nil
		end
		on_done(M.resolve_target(opts.target))
		return nil
	end

	local cwd = opts.cwd or git.default_cwd()
	local root = opts.repository and vim.fs.normalize(opts.repository) or cwd
	if vim.fn.isabsolutepath(root) == 0 then
		root = vim.fs.joinpath(cwd, root)
	end
	return M.repository(root, function(repository, err)
		if not repository then
			on_done(nil, err or "Unable to read the Git remotes")
			return
		end
		local data, load_err = M.for_branch(repository, opts.branch)
		on_done(data and data.target, load_err)
	end)
end

---@param repository AtlasNotesRepository
---@return boolean
function M.has_branch_notes(repository)
	local folder = vim.fs.joinpath(storage.root(), repository.host:lower(), repository.repo_full_name:lower())
	return #vim.fn.globpath(folder, "branch-*/notes.json", false, true) > 0
end

---@param target AtlasStorageTarget
---@param input AtlasNoteInput
---@return AtlasNote|nil, string|nil
function M.add(target, input)
	return change(target, function(document)
		local timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ")
		local note, note_error = normalize_note(vim.tbl_extend("force", input, {
			id = "note_" .. vim.fn.sha256(timestamp .. tostring(vim.uv.hrtime())):sub(1, 16),
			created_at = timestamp,
		}))
		if not note then
			return nil, note_error
		end
		table.insert(document.notes, note)
		return note, nil
	end)
end

---@param target AtlasStorageTarget
---@param id string
---@param patch AtlasNotePatch
---@return AtlasNote|nil, string|nil
function M.update(target, id, patch)
	return change(target, function(document)
		for index, note in ipairs(document.notes) do
			if note.id == id then
				local candidate = {
					id = note.id,
					file_path = note.file_path,
					commit = note.commit,
					start_line = note.start_line,
					end_line = note.end_line,
					body = patch.body or note.body,
					type = patch.type or note.type,
					resolved = note.resolved,
					created_at = note.created_at,
					updated_at = os.date("!%Y-%m-%dT%H:%M:%SZ"),
					context = note.context,
				}
				if patch.resolved ~= nil then
					candidate.resolved = patch.resolved
				end
				local updated, update_error = normalize_note(candidate)
				if not updated then
					return nil, update_error
				end
				document.notes[index] = updated
				return updated, nil
			end
		end
		return nil, "Note not found: " .. id
	end)
end

---@param target AtlasStorageTarget
---@param id string
---@return boolean, string|nil
function M.delete(target, id)
	local deleted, err = change(target, function(document)
		for index, note in ipairs(document.notes) do
			if note.id == id then
				table.remove(document.notes, index)
				return true, nil
			end
		end
		return nil, "Note not found: " .. id
	end)
	return deleted == true, err
end

---@param pr PullRequest
function M.clear(pr)
	if (require("atlas.config").options.pulls or {}).delete_notes ~= true then
		return
	end
	local target, err = pr_target(pr)
	if target then
		err = storage.delete(document_path(target))
	end
	if err then
		notify.warn(err, { vim_notify = true })
		return
	end
	local ui = package.loaded["atlas.pulls.notes.ui"]
	if ui then
		ui.refresh()
	end
end

---@return boolean, string|nil
function M.clear_all()
	for _, path in ipairs(document_paths()) do
		local err = storage.delete(path)
		if err then
			return false, err
		end
	end
	storage.prune()
	return true, nil
end

return M
