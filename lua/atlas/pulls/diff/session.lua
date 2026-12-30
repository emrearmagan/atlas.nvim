local config = require("atlas.config")
local diff = require("atlas.core.git.diff")
local diff_worktree = require("atlas.pulls.diff.worktree")
local git = require("atlas.core.git")
local logger = require("atlas.core.logger")
local notes = require("atlas.pulls.notes")
local notify = require("atlas.core.notify")
local providers = require("atlas.providers")
local request_scope = require("atlas.core.requests")
local reviewed_store = require("atlas.pulls.reviewed")
local worktree = require("atlas.core.git.worktree")

---@class AtlasDiffPullRequestSource
---@field kind "pr"
---@field pr PullRequest

---@class AtlasDiffRefsSource
---@field kind "refs"
---@field base string
---@field head string
---@field branch string|nil The branch the right side shows, nil for a hash or tag.

---@class AtlasDiffWorktreeSource
---@field kind "worktree"
---@field base string|nil Nil splits the changes into staged and unstaged files.
---@field branch string|nil The checked out branch, nil on a detached HEAD.
---@field edit AtlasDiffSession|nil The review this edits, see `atlas.pulls.diff.edit`.
---@field pr PullRequest|nil The pull request in edit mode.

---@alias AtlasDiffSource AtlasDiffPullRequestSource|AtlasDiffRefsSource|AtlasDiffWorktreeSource

---@class AtlasDiffSession
---@field source AtlasDiffSource
---@field provider PullsProvider|nil
---@field range AtlasDiffRange
---@field files AtlasDiffFile[]
---@field commits AtlasGitCommit[]
---@field review PullsReviewData|nil
---@field current_user AtlasUser|nil
---@field notes { target: AtlasStorageTarget, items: AtlasNote[], positions: table<string, AtlasNotePosition> }|nil

---@class AtlasDiffSessionInternal: AtlasDiffSession
--- This is the range that was initially opened like a pr or branch. It mainly just used to determine if the user is viewing a single commit or the full range and come back here
---@field full_range AtlasDiffRange
--- What the commits before (base) and after (head) the shown ones changed, or your edits (head) in edit mode.
--- nil while all commits are shown.
--- THis is used to find where comments and notes are in the shown commits.
---@field hunks { base: table<string, DiffHunk[]>, head: table<string, DiffHunk[]> }|nil
---@field worktree_root string|nil
---@field review_context PullsReviewContext|nil
---@field outdated_hunks table<string, DiffHunk[]>|nil
---@field requests AtlasRequestScope
---@field closed boolean
local Session = {}
Session.__index = Session

---@param session AtlasDiffSessionInternal
---@return table<string, fun(done: fun(value: any, err: string|nil)): { cancel: fun() }|nil>
local function review_starts(session)
	local pr = session.source.pr
	---@cast pr PullRequest
	local provider = session.provider
	---@cast provider PullsProvider
	local starts = {}

	local reviews = provider.capabilities.reviews
	if reviews then
		starts.review = function(done)
			return reviews.fetch(pr, { force_refresh = true }, done)
		end
		if reviews.fetch_review_context then
			starts.review_context = function(done)
				return reviews.fetch_review_context(pr, { force_refresh = true }, done)
			end
		end
	end
	return starts
end

---@param source AtlasDiffSource
---@param root string
---@param head string|nil Nil for the working tree.
---@param done fun(value: { target: AtlasStorageTarget, items: AtlasNote[], positions: table<string, AtlasNotePosition> }|nil, err: string|nil)
---@return { cancel: fun() }
local function load_notes(source, root, head, done)
	local scope = request_scope.new()

	---@param data { target: AtlasStorageTarget, items: AtlasNote[] }|nil
	---@param err string|nil
	local function locate(data, err)
		if not data then
			done(nil, err)
			return
		end
		scope.run(function(found)
			return notes.locate(root, head, data.items, found)
		end, function(positions)
			done({ target = data.target, items = data.items, positions = positions })
		end)
	end

	if source.kind == "pr" then
		locate(notes.for_pull_request(source.pr))
	elseif source.branch then
		local branch = source.branch
		---@cast branch string
		scope.run(function(found)
			return notes.repository(root, found)
		end, function(repository)
			if repository then
				locate(notes.for_branch(repository, branch))
			else
				done(nil)
			end
		end)
	else
		done(nil)
	end
	return { cancel = scope.cancel }
end

---@param session AtlasDiffSessionInternal
---@param values table<string, any>
local function apply_review(session, values)
	if values.notes then
		session.notes = values.notes
	end
	if values.review and session.review then
		for key, value in pairs(values.review) do
			session.review[key] = value
		end
	elseif values.review then
		session.review = values.review
	end
	if session.review_context and values.review_context then
		session.review_context = vim.deepcopy(values.review_context)
	end
end

---@param session AtlasDiffSessionInternal
---@param on_done fun()
local function load_outdated_hunks(session, on_done)
	local context = session.review_context
	if not context then
		on_done()
		return
	end

	local root = session.full_range.root
	local starts = {}
	for _, file in ipairs(session.files) do
		local reviewed = context.outdated_files[file.path]
		-- true means the provider doesn't know which version you reviewed.
		if type(reviewed) == "string" then
			starts[file.path] = function(done)
				return diff.file_hunks(root, reviewed, file.new_blob, done)
			end
		end
	end

	session.requests.all(starts, function(values)
		session.outdated_hunks = values
		on_done()
	end)
end

---@param source AtlasDiffSource
---@param root string
---@param base string
---@param head string|nil
---@param on_done fun(result: { range: AtlasDiffRange, files: AtlasDiffFile[], hunks?: { base: table<string, DiffHunk[]>, head: table<string, DiffHunk[]> } }|nil, err: string|nil)
---@return { cancel: fun() }
local function load_files(source, root, base, head, on_done)
	if source.edit then
		return require("atlas.pulls.diff.edit").load(root, base, on_done)
	end
	if source.kind == "worktree" and not source.base then
		return diff.load_status(root, base, on_done)
	end
	return diff.load(root, base, head, on_done)
end

-- Without a head, your branch's commits are the ones not on the base or the default branch yet. No origin/HEAD means no commits.
---@param source AtlasDiffSource
---@param root string
---@param base string
---@param head string|nil Nil for the working tree.
---@param done fun(commits: AtlasGitCommit[]|nil, err: string|nil)
---@return { cancel: fun() }
local function load_commits(source, root, base, head, done)
	if head then
		return git.branch_commits(root, base .. ".." .. head, done)
	end
	return git.branch_commits(root, (source.base or "origin/HEAD") .. "..HEAD", function(commits)
		done(commits or {})
	end)
end

---@param source AtlasDiffSource
---@param root string
---@param base string
---@param head string|nil Nil for the working tree.
---@param opts { lsp?: boolean, on_progress: fun(message: string) }
---@param on_done fun(session: AtlasDiffSessionInternal|nil, err: string|nil)
---@return { cancel: fun() }
function Session.new(source, root, base, head, opts, on_done)
	local session = setmetatable({
		source = source,
		provider = source.pr and providers.load(source.pr.provider, "pulls"),
		files = {},
		commits = {},
		requests = request_scope.new(),
		closed = false,
	}, Session)
	local pr = source.kind == "pr" and source.pr or nil
	local edited_review = source.edit
	local starts = {}

	if pr then
		local provider = session.provider
		---@cast provider PullsProvider
		local capabilities = provider.capabilities
		session.review_context = capabilities.reviews and { reviewed_files = {}, outdated_files = {} } or nil
		starts = review_starts(session)
		if capabilities.reviews and not capabilities.reviews.set_files_reviewed then
			starts.reviewed = function(done)
				done(reviewed_store.read(pr))
			end
		end
		if provider.shared.users then
			starts.current_user = provider.shared.users.fetch_user
		end
	elseif edited_review then
		starts.review = function(done)
			done(edited_review.review)
		end
		starts.current_user = function(done)
			done(edited_review.current_user)
		end
	elseif source.kind == "refs" then
		-- Marks only live while the diff is open.
		session.review_context = { reviewed_files = {}, outdated_files = {} }
	end
	if not edited_review then
		starts.notes = function(done)
			return load_notes(source, root, head, done)
		end
	end

	if head or not edited_review then
		starts.commits = function(done)
			return load_commits(source, root, base, head, done)
		end
	end
	starts.diff = function(done)
		session.requests.run(function(loaded)
			return load_files(source, root, base, head, loaded)
		end, function(result, err)
			if not result then
				done(nil, err)
				return
			end

			session.full_range = result.range
			session.range = result.range
			session.files = result.files
			session.hunks = result.hunks
			if not opts.lsp or not head or #result.files == 0 then
				done(true)
				return
			end

			opts.on_progress("Preparing worktree...")
			local range = result.range
			local options = config.options.pulls.worktree
			session.requests.run(function(opened)
				return worktree.open(range.root, range.head_revision, pr, options, function(dir, open_err)
					if not dir then
						notify.warn("LSP worktree unavailable: " .. open_err)
					end
					opened(dir)
				end)
			end, function(path)
				session.worktree_root = path
				done(true)
			end)
		end)
		return nil
	end

	opts.on_progress(pr and "Loading changed files and review data..." or "Loading changed files...")
	session.requests.all(starts, function(values, errors)
		if not values.diff then
			session:close()
			on_done(nil, errors.diff)
			return
		end

		if next(errors) then
			notify.warn("Unable to load some review data")
		end
		session.commits = values.commits or {}
		session.current_user = values.current_user
		if values.reviewed then
			values.review_context = reviewed_store.review_context(values.reviewed, session.files)
		end
		apply_review(session, values)
		load_outdated_hunks(session, function()
			on_done(session, nil)
		end)
	end)

	return {
		cancel = function()
			session:close()
		end,
	}
end

function Session:close()
	if self.closed then
		return
	end

	self.closed = true
	self.requests.cancel()

	if self.worktree_root then
		diff_worktree.discard(self.range.root, self.worktree_root)
	end
end

---@param files AtlasDiffFile[]
---@param reviewed boolean
function Session:set_reviewed(files, reviewed)
	local context = self.review_context
	---@cast context -nil
	local paths = {}
	for _, file in ipairs(files) do
		context.reviewed_files[file.path] = reviewed or nil
		context.outdated_files[file.path] = nil
		paths[#paths + 1] = file.path
	end

	local pr = self.source.pr
	if not pr then
		return
	end
	local provider = self.provider
	---@cast provider PullsProvider
	local reviews = provider.capabilities.reviews
	---@cast reviews -nil
	if not reviews.set_files_reviewed then
		local err = reviewed_store.set(pr, files, reviewed)
		if err then
			notify.error("Unable to update reviewed files\n\n" .. err, { vim_notify = true })
		end
		return
	end

	reviews.set_files_reviewed(pr, paths, reviewed, function(ok, err)
		if ok then
			return
		end

		logger.logerror("diff.set_files_reviewed failed", {
			provider = pr.provider,
			repo = pr.repo_full_name,
			pr_id = pr.id,
			paths = paths,
			error = err,
		})
		local message = "Unable to update reviewed files" .. (err and "\n\n" .. err or "")
		notify.error(message, { vim_notify = true })
	end)
end

---@param files AtlasDiffFile[]
---@param staged boolean
---@param on_done fun()
function Session:set_staged(files, staged, on_done)
	local root = self.range.root
	local args = { staged and "add" or "reset", "--" }
	for _, file in ipairs(files) do
		args[#args + 1] = file.path
		-- A staged rename only unstages fully with both paths.
		if file.old_path then
			args[#args + 1] = file.old_path
		end
	end

	self.requests.run(function(done)
		return git.run(args, { cwd = root }, done)
	end, function(result)
		if result.code ~= 0 then
			notify.error("Unable to update staged files\n\n" .. vim.trim(result.stderr), { vim_notify = true })
			return
		end
		self:reload_files(on_done)
	end)
end

---@param files AtlasDiffFile[]
---@param on_done fun()
function Session:discard_changes(files, on_done)
	local root = self.range.root
	local tracked, untracked = {}, {}
	for _, file in ipairs(files) do
		table.insert(file.status == "added" and untracked or tracked, file.path)
	end

	local starts = {}
	if #tracked > 0 then
		starts.tracked = function(done)
			return git.run(vim.list_extend({ "restore", "--" }, tracked), { cwd = root }, done)
		end
	end
	if #untracked > 0 then
		starts.untracked = function(done)
			return git.run(vim.list_extend({ "clean", "-f", "--" }, untracked), { cwd = root }, done)
		end
	end

	self.requests.all(starts, function(results)
		for _, result in pairs(results) do
			if result.code ~= 0 then
				notify.error("Unable to discard changes\n\n" .. vim.trim(result.stderr), { vim_notify = true })
			end
		end
		self:reload_files(on_done)
	end)
end

---@param on_done fun()
function Session:reload_files(on_done)
	local source, range = self.source, self.range

	---@param base string
	local function load(base)
		self.requests.run(function(done)
			return load_files(source, range.root, base, range.head_revision, done)
		end, function(loaded, err)
			if not loaded then
				notify.error("Unable to load changed files\n\n" .. err, { vim_notify = true })
				return
			end

			self.files = loaded.files
			self.hunks = loaded.hunks
			on_done()
		end)
	end

	if source.kind ~= "worktree" then
		load(range.base_revision)
		return
	end

	-- The base and your commits can change while the diff is open, e.g. after a commit.
	local starts = {
		base = function(done)
			return git.resolve_commit(range.root, source.base or "HEAD", done)
		end,
	}
	if not source.edit then
		starts.commits = function(done)
			return load_commits(source, range.root, range.base_revision, range.head_revision, done)
		end
	end

	self.requests.all(starts, function(values, errors)
		local base = values.base
		if not base then
			notify.error("Unable to load changed files\n\n" .. errors.base, { vim_notify = true })
			return
		end
		range.base_revision = base
		self.commits = values.commits or self.commits
		load(base)
	end)
end

---@param on_done fun(ok: boolean)
function Session:reload(on_done)
	local source = self.source
	local range = self.full_range
	local starts = source.kind == "pr" and review_starts(self) or {}
	if not source.edit then
		starts.notes = function(done)
			return load_notes(source, range.root, range.head_revision, done)
		end
	end
	self.requests.all(starts, function(values, errors)
		apply_review(self, values)
		if next(errors) then
			notify.warn("Unable to load some review data")
		end
		on_done(next(errors) == nil)
	end)
end

---@param from AtlasGitCommit|nil
---@param to AtlasGitCommit|nil
---@param on_done fun()
function Session:show_commits(from, to, on_done)
	local full_range = self.full_range
	if not from or not to then
		self.range = full_range
		self:reload_files(on_done)
		return
	end

	local base, head = from.hash .. "^", to.hash
	self.requests.all({
		base_hunks = function(done)
			return diff.hunks(full_range.root, full_range.base_revision, base, done)
		end,
		head_hunks = function(done)
			return diff.hunks(full_range.root, full_range.head_revision, head, done)
		end,
		diff = function(done)
			return diff.load(full_range.root, base, head, done)
		end,
	}, function(values, errors)
		local result = values.diff
		local _, err = next(errors)
		if not result or err then
			notify.error("Unable to load changed files" .. (err and "\n\n" .. err or ""), { vim_notify = true })
			return
		end
		if #result.files == 0 then
			notify.info("No changed files")
			return
		end

		self.range = result.range
		self.files = result.files
		self.hunks = { base = values.base_hunks, head = values.head_hunks }
		on_done()
	end)
end

---@return AtlasGitCommit[]|nil
function Session:shown_commits()
	if self.range == self.full_range then
		return nil
	end

	local shown = {}
	for _, commit in ipairs(self.commits) do
		if commit.hash == self.range.head_revision or #shown > 0 then
			shown[#shown + 1] = commit
			if commit.parent == self.range.base_revision then
				break
			end
		end
	end

	return shown
end

-- Comments and notes are stored on PR lines. When only some commits are shown, this finds where
-- those lines are in them, or nil if another commit changed them. In edit mode they follow your
-- edits instead. With all commits shown you just get the same lines back.
---@param path string
---@param side "LEFT"|"RIGHT" LEFT lines are at the PR base, RIGHT lines at the PR head.
---@param start_line integer|nil nil for a single line.
---@param end_line integer
---@return integer|nil start_line Lines in the shown commits, nil when another commit changed the range.
---@return integer|nil end_line
function Session:map_range(path, side, start_line, end_line)
	if not self.hunks then
		return start_line, end_line
	end

	local hunks = (side == "LEFT" and self.hunks.base or self.hunks.head)[path] or {}
	if self.source.edit then
		-- Keep comments on edited lines instead of hiding them
		return start_line and diff.map_line(hunks, "LEFT", start_line), (diff.map_line(hunks, "LEFT", end_line))
	end

	local first, last = diff.map_range(hunks, "LEFT", start_line or end_line, end_line)
	return start_line and first, last
end

-- New comments and notes are always stored on PR lines. When only some commits are shown, this finds
-- where lines on screen are in the PR, or nil if another commit changed them. With all commits
-- shown you just get the same lines back.
---@param path string
---@param side "LEFT"|"RIGHT" LEFT lines become PR base lines, RIGHT lines PR head lines.
---@param start_line integer|nil nil for a single line.
---@param end_line integer|nil nil stays nil.
---@return integer|nil start_line
---@return integer|nil end_line
function Session:pr_range(path, side, start_line, end_line)
	if not self.hunks or not end_line then
		return start_line, end_line
	end

	local hunks = side == "LEFT" and self.hunks.base or self.hunks.head
	local first, last = diff.map_range(hunks[path] or {}, "RIGHT", start_line or end_line, end_line)
	return start_line and first, last
end

-- Lines in the shown commits that other commits change, or the lines you edited in edit mode.
-- Empty while all commits are shown.
---@param path string
---@param side "LEFT"|"RIGHT"
---@return integer[]
function Session:changed_lines(path, side)
	local lines = {}
	if not self.hunks then
		return lines
	end

	local hunks = side == "LEFT" and self.hunks.base or self.hunks.head
	for _, hunk in ipairs(hunks[path] or {}) do
		for line = hunk.new_start, hunk.new_start + hunk.new_count - 1 do
			lines[#lines + 1] = line
		end
	end
	return lines
end

---@param path string
---@return integer[]
function Session:outdated_lines(path)
	local lines = {}
	local outdated = self.review_context and self.review_context.outdated_files or {}
	if self:shown_commits() or not outdated[path] or not self.outdated_hunks then
		return lines
	end

	for _, hunk in ipairs(self.outdated_hunks[path] or {}) do
		local first = hunk.new_count == 0 and math.max(hunk.new_start, 1) or hunk.new_start
		for line = first, first + math.max(hunk.new_count, 1) - 1 do
			lines[#lines + 1] = line
		end
	end
	return lines
end

---@return string|nil
function Session:head_worktree()
	-- The worktree is checked out at the head of the full range, so on a single commit it would show the wrong
	-- right side. That why commit views have no LSP (for now).
	-- I mean we could switch the worktree to the commit, but then
	-- open buffers need reloading, the LSP reindexes on every step and other Neovims on the same PR get their files
	-- swapped under them. Not worth it yet..
	return not self:shown_commits() and self.worktree_root or nil
end

---@param note AtlasNote
function Session:put_note(note)
	local data = self.notes
	---@cast data -nil
	for index, existing in ipairs(data.items) do
		if existing.id == note.id then
			data.items[index] = note
			return
		end
	end

	data.items[#data.items + 1] = note
	data.positions[note.id] = { start_line = note.start_line, end_line = note.end_line, outdated = false }
end

---@param note AtlasNote
function Session:remove_note(note)
	local data = self.notes
	---@cast data -nil
	for index, existing in ipairs(data.items) do
		if existing.id == note.id then
			table.remove(data.items, index)
			break
		end
	end
	data.positions[note.id] = nil
end

return Session
