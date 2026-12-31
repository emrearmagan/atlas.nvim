local checkout = require("atlas.core.git.checkout")
local config = require("atlas.config")
local console = require("atlas.ui.console")
local diff_session = require("atlas.pulls.diff.session")
local git = require("atlas.core.git")
local loading = require("atlas.ui.loading")
local logger = require("atlas.core.logger")
local providers = require("atlas.providers")
local request_scope = require("atlas.core.requests")
local reviewed_store = require("atlas.pulls.reviewed")
local viewer = require("atlas.pulls.diff.viewer")
local worktree = require("atlas.core.git.worktree")

local M = {}

vim.api.nvim_create_autocmd("VimLeavePre", {
	group = vim.api.nvim_create_augroup("AtlasDiffWorktrees", { clear = true }),
	callback = function()
		worktree.shutdown()
	end,
})

local function prune()
	worktree.prune()
	checkout.prune()
	reviewed_store.prune()
end

---@param root string
---@param name string A branch, or "HEAD" for the checked out one.
---@param on_done fun(branch: string|nil)
---@return { cancel: fun() }
local function load_branch(root, name, on_done)
	if name == "HEAD" then
		return git.current_branch(root, on_done)
	end
	return git.rev_exists(root, "refs/heads/" .. name, function(exists)
		on_done(exists and name or nil)
	end)
end

---@param root string
---@param base string|nil
---@param head string
---@param branch string|nil
---@param requests AtlasRequestScope
---@param on_prepared fun(root: string, base: string, head: string, source: AtlasDiffSource)
---@param fail fun(title: string, description?: string)
local function prepare_commits(root, base, head, branch, requests, on_prepared, fail)
	requests.run(function(done)
		return git.resolve_commit(root, head, done)
	end, function(head_hash, head_err)
		if not head_hash then
			fail("Unable to resolve commit: " .. head, head_err)
			return
		end

		requests.run(function(done)
			return git.resolve_commit(root, base or head_hash .. "^", done)
		end, function(base_hash, base_err)
			if not base_hash then
				fail("Unable to resolve base commit", base_err)
				return
			end

			on_prepared(
				root,
				base_hash,
				head_hash,
				{ kind = "refs", base = base or head .. "^", head = head, branch = branch }
			)
		end)
	end)
end

local function start_loading(message, context, on_done)
	console.clear()
	local requests = request_scope.new()
	local options = vim.deepcopy(config.options.pulls.diff)
	---@cast options AtlasPullsDiffConfig
	options.open_cmd = config.diff_command()
	if context.edit then
		-- Edit mode compares its two sections with different bases, which Diffview can't show so fall back to AtlasDiff.
		if options.open_cmd == "DiffviewOpen" then
			options.open_cmd = "AtlasDiff"
		end

		-- Comments could still be usefull in edit mode, so they are still shown but as virtual text.
		options.comment_display = "virtual_text"
	end

	context.command = options.open_cmd

	local label = context.kind == "pr" and string.format("%s #%s", context.repo, context.pr_id)
		or context.kind == "commit" and context.commit:sub(1, 8)
		or context.kind == "worktree" and string.format("%s..working tree", context.base)
		or string.format("%s...%s", context.base, context.head)
	local view = loading.open(message, requests.cancel, label)

	local function fail(title, description)
		requests.cancel()

		local err = title
		if description and description ~= "" then
			err = title .. "\n\n" .. description
		end

		context.error = err
		logger.logerror("diff.open failed", context)
		view:error(err)

		if on_done then
			on_done(err)
		end
	end

	---@param root string
	---@param base string
	---@param head string|nil
	---@param source AtlasDiffSource
	local function on_prepared(root, base, head, source)
		context.root = root
		context.base = base
		context.head = head

		-- Diffview uses revision buffers, so it doesn't need an LSP worktree.
		requests.run(function(done)
			return diff_session.new(source, root, base, head, {
				lsp = options.lsp.enabled and options.open_cmd ~= "DiffviewOpen",
				on_progress = function(update)
					view:update(update)
				end,
			}, done)
		end, function(session, err)
			if not session then
				fail("Unable to load changed files", err)
				return
			end

			local opened, open_err = pcall(viewer.open, session, options, { path = context.path, line = context.line })
			if not opened then
				session:close()
				fail("Unable to open diff", open_err)
				return
			end

			view:finish()
			prune()
			if on_done then
				on_done(nil)
			end
		end)
	end

	return view, requests, fail, on_prepared
end

-- Accepts a PR reference: provider ID, repository name and PR ID.
---@param ref { provider: AtlasProviderId, repo_full_name: string, id: string|number }
---@param opts? {
--- root?: string,
--- path?: string, -- File to show first, relative to the repository.
--- line?: integer, -- Line to put the cursor on in that file.
---}
---@param on_done (fun(err: string|nil))|nil
function M.open_pr(ref, opts, on_done)
	opts = opts or {}
	local cwd = opts.root or git.default_cwd()
	local view, requests, fail, on_prepared = start_loading("Loading pull request...", {
		kind = "pr",
		provider = ref.provider,
		repo = ref.repo_full_name,
		pr_id = ref.id,
		path = opts.path,
		line = opts.line,
	}, on_done)

	if not config.provider_options(ref.provider) then
		fail("Pull request provider is not configured: " .. ref.provider)
		return
	end

	local provider = providers.load(ref.provider, "pulls")
	if not provider then
		fail("Unable to load pull request provider: " .. ref.provider)
		return
	end
	---@cast provider PullsProvider

	requests.run(function(done)
		return provider.capabilities.core.fetch_by_refs({ ref }, { force_refresh = true }, done)
	end, function(pulls, err)
		local pr = pulls and pulls[1]
		if not pr then
			fail("Unable to load pull request", err)
			return
		end

		view:update("Preparing repository...")
		requests.run(function(done)
			return checkout.prepare_diff(pr, cwd, function(message)
				view:update(message)
			end, done)
		end, function(prepared, prepare_err)
			if not prepared then
				fail("Unable to prepare repository", prepare_err)
				return
			end

			on_prepared(prepared.root, prepared.base_revision, prepared.head_revision, { kind = "pr", pr = pr })
		end)
	end)
end

-- Accepts a commit revision and an optional repository path.
---@param opts {
--- commit: string,
--- root?: string,
--- path?: string, -- File to show first, relative to the repository.
--- line?: integer, -- Line to put the cursor on in that file.
---}
---@param on_done (fun(err: string|nil))|nil
function M.open_commit(opts, on_done)
	local cwd = opts.root or git.default_cwd()
	local _, requests, fail, on_prepared = start_loading("Preparing commit diff...", {
		kind = "commit",
		root = cwd,
		commit = opts.commit,
		path = opts.path,
		line = opts.line,
	}, on_done)

	requests.run(function(done)
		return git.repo_root(cwd, done)
	end, function(root, err)
		if not root then
			fail("Unable to open diff", err)
			return
		end

		prepare_commits(root, nil, opts.commit, nil, requests, on_prepared, fail)
	end)
end

-- Accepts a pull request or commit resolved from a URL or reference. A commit's repository is used locally or cloned like for pull requests.
---@param target AtlasTarget
---@param on_done (fun(err: string|nil))|nil
function M.open_target(target, on_done)
	local repo_full_name, id = target.repo_full_name, target.id
	---@cast repo_full_name string
	---@cast id string|number

	if target.entity == "pr" then
		M.open_pr({ provider = target.provider, repo_full_name = repo_full_name, id = id }, nil, on_done)
		return
	elseif target.entity ~= "commit" then
		local err = "Nothing to diff for this link"
		require("atlas.core.notify").warn(err)
		if on_done then
			on_done(err)
		end
		return
	end

	local commit = tostring(id)
	local view, requests, fail, on_prepared =
		start_loading("Preparing commit diff...", { kind = "commit", commit = commit }, on_done)

	requests.run(function(done)
		return checkout.prepare_commit(repo_full_name, target.url, commit, {
			clone = true,
			on_progress = function(message)
				view:update(message)
			end,
		}, done)
	end, function(root, err)
		if not root then
			fail("Unable to prepare repository", err)
			return
		end

		prepare_commits(root, nil, commit, nil, requests, on_prepared, fail)
	end)
end

-- Accepts base/head revisions and an optional repository path.
---@param opts { base: string, head: string, root?: string }
---@param on_done (fun(err: string|nil))|nil
function M.open_range(opts, on_done)
	local cwd = opts.root or git.default_cwd()
	local _, requests, fail, on_prepared = start_loading("Preparing diff...", {
		kind = "range",
		root = cwd,
		base = opts.base,
		head = opts.head,
	}, on_done)

	requests.run(function(done)
		return git.repo_root(cwd, done)
	end, function(root, err)
		if not root then
			fail("Unable to open diff", err)
			return
		end

		requests.run(function(done)
			return load_branch(root, opts.head, done)
		end, function(branch)
			prepare_commits(root, opts.base, opts.head, branch, requests, on_prepared, fail)
		end)
	end)
end

-- Accepts a revision to compare with the working tree and an optional repository path.
---@param opts { base?: string, root?: string, edit?: AtlasDiffSession }
---@param on_done (fun(err: string|nil))|nil
function M.open_worktree(opts, on_done)
	local cwd = opts.root or git.default_cwd()
	local ref = opts.base or "HEAD"
	local _, requests, fail, on_prepared = start_loading("Preparing diff...", {
		kind = "worktree",
		root = cwd,
		base = ref,
		edit = opts.edit ~= nil,
	}, on_done)

	requests.run(function(done)
		return git.repo_root(cwd, done)
	end, function(root, err)
		if not root then
			fail("Unable to open diff", err)
			return
		end

		requests.run(function(done)
			return git.resolve_base(root, ref, done)
		end, function(base, base_err)
			if not base then
				fail("Unable to resolve commit: " .. ref, base_err)
				return
			end

			requests.run(function(done)
				return load_branch(root, "HEAD", done)
			end, function(branch)
				local edit = opts.edit
				on_prepared(root, base, nil, {
					kind = "worktree",
					base = opts.base,
					branch = branch,
					edit = edit,
					pr = edit and edit.source.pr,
				})
			end)
		end)
	end)
end

---@param changed AtlasStorageTarget|PullRequest
function M.refresh(changed)
	---@param session AtlasDiffSessionInternal
	---@return boolean
	local function shows(session)
		if changed.ref then
			return session.notes ~= nil and session.notes.target.ref == changed.ref
		end
		---@cast changed PullRequest
		local pr = session.source.pr
		return pr ~= nil
			and pr.provider == changed.provider
			and pr.repo_full_name == changed.repo_full_name
			and tostring(pr.id) == tostring(changed.id)
	end

	for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
		local open = viewer.find(tabpage)
		if open and shows(open.session) then
			open:run_action("refresh_review")
		end
	end
end

---@param session AtlasDiffSession
function M.reopen(session)
	local source = session.source
	local root = session.range.root
	if source.kind == "pr" then
		local pr = source.pr
		M.open_pr(pr, { root = root })
		return
	end
	if source.kind == "worktree" then
		M.open_worktree({ base = source.base, root = root, edit = source.edit })
		return
	end

	M.open_range({ base = source.base, head = source.head, root = root })
end

return M
