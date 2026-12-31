local core_git = require("atlas.core.git")

local CACHE = vim.fn.stdpath("cache") .. "/atlas/worktrees"
local DEFAULT = CACHE .. "/owner-repo/abcdef012345"

local function fresh()
	package.loaded["atlas.core.git.worktree"] = nil
	return (require("atlas.core.git.worktree"))
end

---@param worktree table
---@param cfg table|nil
---@return string|nil dir
---@return string|nil err
local function claim(worktree, cfg)
	local ctx, err = worktree.claim(
		"/home/dev/code/repo.nvim",
		"abcdef0123456789abcdef0123456789abcdef01",
		{ repo_full_name = "owner/repo" },
		cfg
	)
	return ctx and ctx.dir, err
end

-- Scripted git runner: answers each command from `responses`, keyed by the subcommand that follows
-- `-C <path>`. Records every invocation so specs can assert what ran and what did not.
---@param responses table<string, { code: integer, stdout: string|nil, stderr: string|nil }>
---@return { calls: string[][] }
local function fake_git(responses)
	local recorder = { calls = {} }
	stub(core_git, "run", function(args, _, on_done)
		table.insert(recorder.calls, args)
		local key = args[3] .. (args[4] and (" " .. args[4]) or "")
		local response = responses[key] or responses[args[3]] or { code = 1, stderr = "unexpected: " .. key }
		on_done({
			code = response.code,
			stdout = response.stdout or "",
			stderr = response.stderr or "",
			signal = 0,
		})
		return { cancel = function() end }
	end)
	return recorder
end

-- Every worktree is locked: Git only removes or replaces one when `--force` is given twice.
---@return string[] removed
local function locked_git()
	local removed = {}
	stub(core_git, "run", function(args, _, on_done)
		local forced = #vim.tbl_filter(function(arg)
			return arg == "--force"
		end, args) == 2
		if forced and args[4] == "remove" then
			table.insert(removed, args[#args])
		end
		on_done({ code = forced and 0 or 128, stdout = "", stderr = forced and "" or "worktree is locked" })
		return { cancel = function() end }
	end)
	return removed
end

---@param calls string[][]
---@param subcommand string
---@return boolean
local function ran(calls, subcommand)
	for _, args in ipairs(calls) do
		if args[3] == "worktree" and args[4] == subcommand then
			return true
		end
	end
	return false
end

describe("worktree", function()
	local worktree

	before_each(function()
		worktree = fresh()
	end)

	describe("claim directory", function()
		it("separates commits and pull requests under the repository slug", function()
			local root = "/home/dev/code/repo.nvim"
			for _, case in ipairs({
				{ "abcdef0123456789abcdef0123456789abcdef01", nil, "abcdef012345" },
				{ "abcdef0123456789abcdef0123456789abcdef01", nil, "abcdef012345", { link = {} } },
				{ "0123456789abcdef0123456789abcdef01234567", nil, "0123456789ab" },
				{ "abcdef0123456789abcdef0123456789abcdef01", 1234, "pr-1234" },
				{ "abcdef0123456789abcdef0123456789abcdef01", 2, "pr-2" },
			}) do
				local ctx = fresh().claim(root, case[1], { repo_full_name = "owner/repo", id = case[2] }, case[4])
				assert.equal(CACHE .. "/owner-repo/" .. case[3], ctx and ctx.dir)
			end
		end)

		it("falls back to the repo root basename", function()
			for _, root in ipairs({ "/home/dev/code/repo.nvim", "/home/dev/code/repo.nvim/" }) do
				local ctx = fresh().claim(root, "abcdef0123456789abcdef0123456789abcdef01", nil)
				assert.equal(CACHE .. "/repo-nvim/abcdef012345", ctx and ctx.dir)
			end
		end)

		it("accepts an absolute string override", function()
			for _, dir in ipairs({ "/var/tmp/review", "/var/tmp/review/" }) do
				assert.equal("/var/tmp/review", claim(fresh(), { dir = dir }))
			end
		end)

		it("calls a function override with the context and the default", function()
			local seen
			local dir = claim(worktree, {
				dir = function(ctx)
					seen = ctx
					return "/var/tmp/" .. ctx.head_sha:sub(1, 7)
				end,
			})

			assert.equal("/var/tmp/abcdef0", dir)
			assert.equal("owner/repo", seen.pr.repo_full_name)
			assert.equal("/home/dev/code/repo.nvim", seen.repo_root)
			assert.equal(DEFAULT, seen.dir)
		end)

		it("uses the default when the function returns nil", function()
			assert.equal(
				DEFAULT,
				claim(worktree, {
					dir = function()
						return nil
					end,
				})
			)
		end)

		it("reports an error when the function raises", function()
			local dir, err = claim(worktree, {
				dir = function()
					error("boom")
				end,
			})

			assert.is_nil(dir)
			assert.is_truthy(err and err:find("boom", 1, true))
		end)

		it("rejects a non-string return value", function()
			---@type any
			local invalid_dir = function()
				return 42
			end
			local dir, err = claim(worktree, { dir = invalid_dir })

			assert.is_nil(dir)
			assert.is_truthy(err)
		end)
	end)

	describe("validate", function()
		it("accepts an absent, empty or well formed config", function()
			assert.is_true(worktree.validate(nil))
			assert.is_true(worktree.validate({}))
			assert.is_true(worktree.validate({
				dir = "/var/tmp/review",
				link = { "node_modules", ".venv", "packages/app/node_modules" },
				on_create = function() end,
				create = function() end,
				remove = function() end,
			}))
		end)

		it("rejects invalid settings and links outside the repository or into .git", function()
			for _, config in ipairs({
				{ dir = 42 },
				{ dir = "review" },
				{ on_create = "cmake" },
				{ create = "wt", remove = function() end },
				{ create = function() end },
				{ remove = function() end },
				{ link = { 42 } },
				{ link = { "" } },
				{ link = { "/etc" } },
				{ link = { ".." } },
				{ link = { "../secrets" } },
				{ link = { "packages/../../secrets" } },
				{ link = { "packages/.." } },
				{ link = { ".git" } },
				{ link = { ".git/hooks" } },
			}) do
				assert.is_false(worktree.validate(config))
			end
		end)
	end)

	describe("remove and ensure on existing directories", function()
		local tmp, reviews, status, statuses

		before_each(function()
			local dir = vim.fn.tempname()
			vim.fn.mkdir(dir .. "/reviews", "p")
			tmp = assert(vim.uv.fs_realpath(dir))
			reviews = tmp .. "/reviews"
			-- git status for edits runs synchronously, outside core_git.run.
			status, statuses = { code = 0, stdout = "" }, {}
			stub(vim, "system", function(args)
				table.insert(statuses, args)
				return {
					wait = function()
						return type(status) == "function" and status(args) or status
					end,
				}
			end)
		end)

		after_each(function()
			vim.fn.delete(tmp, "rf")
			vim.fn.delete(CACHE .. "/repo", "rf")
			vim.fn.delete(CACHE .. "/owner-repo", "rf")
			vim.fn.delete(CACHE .. "-other", "rf")
		end)

		it("isolates simultaneous sessions and reuses a directory only after discard", function()
			fake_git({ ["worktree remove"] = { code = 0 } })
			local first = assert(claim(worktree))
			local second = assert(claim(worktree))

			assert.equal(DEFAULT, first)
			assert.equal(first .. "-2", second)

			worktree.discard("/home/dev/code/repo.nvim", first)
			assert.equal(first, claim(worktree))
			assert.equal(first .. "-3", claim(worktree))
		end)

		it("remove deletes by hand only below the cache root", function()
			local inside = CACHE .. "/repo/pr-1"
			vim.fn.mkdir(inside, "p")
			fake_git({
				["worktree remove"] = { code = 128, stderr = "not a working tree" },
				["worktree prune"] = { code = 0 },
			})

			worktree.discard("/home/dev/code/repo.nvim", inside)
			worktree.discard("/home/dev/code/repo.nvim", reviews)

			assert.equal(0, vim.fn.isdirectory(inside))
			assert.equal(1, vim.fn.isdirectory(reviews))
		end)

		it("removes locked worktrees only below the cache root and never deletes the others", function()
			local removed = locked_git()
			local dirs = {
				CACHE .. "/repo/pr-1",
				CACHE .. "/repo/pr-2/",
				CACHE,
				CACHE .. "/",
				CACHE .. "-other/repo",
				reviews,
			}
			for _, dir in ipairs(dirs) do
				vim.fn.mkdir(dir, "p")
			end

			for _, dir in ipairs(dirs) do
				worktree.discard("/home/dev/code/repo.nvim", dir)
			end

			assert.same({ CACHE .. "/repo/pr-1", CACHE .. "/repo/pr-2/" }, removed)
			for _, dir in ipairs(dirs) do
				assert.equal(1, vim.fn.isdirectory(dir))
			end
		end)

		it("ensure takes over a locked worktree path only below the cache root", function()
			locked_git()
			local function ensure(dir)
				local result, err
				worktree.ensure(
					{
						repo_root = "/home/dev/code/repo.nvim",
						head_sha = "abcdef0123456789abcdef0123456789abcdef01",
						dir = dir,
					},
					nil,
					nil,
					function(value, ensure_err)
						result, err = value, ensure_err
					end
				)
				return result, err
			end

			assert.equal(CACHE .. "/repo/pr-1", (ensure(CACHE .. "/repo/pr-1")))
			local dir, err = ensure(tmp .. "/new")
			assert.is_nil(dir)
			assert.matches("locked", assert(err))
		end)

		it("ensure refuses an existing directory that is not a worktree of the repository", function()
			local calls = fake_git({
				["worktree list"] = {
					code = 0,
					stdout = "worktree /home/dev/code/repo.nvim\nHEAD 0123\nbranch refs/heads/main\n\n",
				},
			})
			local result, err

			worktree.ensure(
				{
					repo_root = "/home/dev/code/repo.nvim",
					head_sha = "abcdef0123456789abcdef0123456789abcdef01",
					dir = reviews,
				},
				nil,
				nil,
				function(dir, ensure_err)
					result, err = dir, ensure_err
				end
			)

			assert.is_nil(result)
			assert.is_truthy(err and err:find("not a worktree", 1, true))
			assert.equal(1, vim.fn.isdirectory(reviews))
			assert.is_false(ran(calls.calls, "add"))
			assert.is_false(ran(calls.calls, "remove"))
		end)

		it("ensure rebuilds an unregistered directory below the cache root", function()
			local dir = CACHE .. "/repo/pr-1"
			vim.fn.mkdir(dir, "p")
			local calls = fake_git({
				["worktree list"] = { code = 0, stdout = "worktree /home/dev/code/repo.nvim\n\n" },
				["worktree remove"] = { code = 128, stderr = "not a working tree" },
				["worktree prune"] = { code = 0 },
				["worktree add"] = { code = 0 },
			})
			local result

			worktree.ensure(
				{
					repo_root = "/home/dev/code/repo.nvim",
					head_sha = "abcdef0123456789abcdef0123456789abcdef01",
					dir = dir,
				},
				nil,
				nil,
				function(created)
					result = created
				end
			)

			assert.equal(dir, result)
			assert.equal(0, vim.fn.isdirectory(dir))
			assert.is_true(ran(calls.calls, "add"))
		end)

		it("ensure reuses a registered worktree at the same head", function()
			local dir = reviews
			local calls = fake_git({
				["worktree list"] = {
					code = 0,
					stdout = "worktree /home/dev/code/repo.nvim\n\nworktree " .. dir .. "\ndetached\n\n",
				},
				["rev-parse"] = { code = 0, stdout = "abcdef0123456789abcdef0123456789abcdef01\n" },
			})
			local result
			local hooked = false

			worktree.ensure(
				{
					repo_root = "/home/dev/code/repo.nvim",
					head_sha = "abcdef0123456789abcdef0123456789abcdef01",
					dir = dir,
				},
				{
					on_create = function()
						hooked = true
					end,
				},
				nil,
				function(created)
					result = created
				end
			)

			assert.equal(dir, result)
			assert.equal(1, vim.fn.isdirectory(dir))
			assert.is_false(ran(calls.calls, "add"))
			assert.is_false(ran(calls.calls, "remove"))
			assert.is_false(hooked)
		end)

		it("ensure recreates a registered worktree at a different head", function()
			local dir = reviews
			local calls = fake_git({
				["worktree list"] = { code = 0, stdout = "worktree " .. dir .. "\ndetached\n\n" },
				["rev-parse"] = { code = 0, stdout = "0123456789abcdef0123456789abcdef01234567\n" },
				["worktree remove"] = { code = 0 },
				["worktree add"] = { code = 0 },
			})
			local result
			local hook_ctx

			worktree.ensure(
				{
					repo_root = "/home/dev/code/repo.nvim",
					head_sha = "abcdef0123456789abcdef0123456789abcdef01",
					pr = { repo_full_name = "owner/repo", id = 7 },
					dir = dir,
				},
				{
					on_create = function(ctx, done)
						hook_ctx = ctx
						done()
					end,
				},
				nil,
				function(created)
					result = created
				end
			)
			vim.wait(0)

			assert.equal(dir, result)
			assert.equal(1, vim.fn.isdirectory(dir))
			assert.is_true(ran(calls.calls, "remove"))
			assert.is_true(ran(calls.calls, "add"))
			assert.same({
				dir = dir,
				repo_root = "/home/dev/code/repo.nvim",
				head_sha = "abcdef0123456789abcdef0123456789abcdef01",
				pr = { repo_full_name = "owner/repo", id = 7 },
			}, hook_ctx)
		end)

		it("ensure keeps a worktree with edits at a different head", function()
			local dir = reviews
			local calls = fake_git({
				["worktree list"] = { code = 0, stdout = "worktree " .. dir .. "\ndetached\n\n" },
				["rev-parse"] = { code = 0, stdout = "0123456789abcdef0123456789abcdef01234567\n" },
			})
			status = { code = 0, stdout = " M lua/init.lua\n" }
			local result, message

			worktree.ensure(
				{
					repo_root = "/home/dev/code/repo.nvim",
					head_sha = "abcdef0123456789abcdef0123456789abcdef01",
					dir = dir,
				},
				nil,
				nil,
				function(path, err)
					result, message = path, err
				end
			)

			assert.is_nil(result)
			assert.equal("stale", message)
			assert.is_false(ran(calls.calls, "remove"))
			assert.is_false(ran(calls.calls, "add"))
		end)

		it("ensure replaces a worktree with edits at a different head when asked", function()
			local dir = reviews
			local calls = fake_git({
				["worktree list"] = { code = 0, stdout = "worktree " .. dir .. "\ndetached\n\n" },
				["rev-parse"] = { code = 0, stdout = "0123456789abcdef0123456789abcdef01234567\n" },
				["worktree remove"] = { code = 0 },
				["worktree add"] = { code = 0 },
			})
			status = { code = 0, stdout = " M lua/init.lua\n" }
			local result

			worktree.ensure(
				{
					repo_root = "/home/dev/code/repo.nvim",
					head_sha = "abcdef0123456789abcdef0123456789abcdef01",
					dir = dir,
				},
				nil,
				true,
				function(path)
					result = path
				end
			)

			assert.equal(dir, result)
			assert.is_true(ran(calls.calls, "remove"))
			assert.is_true(ran(calls.calls, "add"))
		end)

		it("counts changes and unreadable status as dirty, but not the links it added", function()
			local dir = CACHE .. "/repo/pr-1"
			vim.fn.mkdir(dir, "p")
			for _, case in ipairs({
				{ status = { code = 0, stdout = "" }, dirty = false },
				{ status = { code = 0, stdout = "?? new.lua\n" }, dirty = true },
				{ status = { code = 128, stdout = "" }, dirty = true },
			}) do
				status, statuses = case.status, {}
				assert.equal(case.dirty, worktree.is_dirty(dir, { link = { "node_modules" } }))
				assert.equal(":(exclude)node_modules", statuses[1][#statuses[1]])
			end
		end)

		it("shutdown removes only worktrees without edits", function()
			local clean = assert(claim(worktree))
			local edited = assert(claim(worktree))
			vim.fn.mkdir(clean, "p")
			vim.fn.mkdir(edited, "p")
			status = function(args)
				return { code = 0, stdout = args[3] == edited and " M init.lua\n" or "" }
			end

			worktree.shutdown()

			local removed = vim.tbl_map(
				function(args)
					return args[#args]
				end,
				vim.tbl_filter(function(args)
					return args[5] == "remove"
				end, statuses)
			)
			assert.same({ clean }, removed)
		end)

		it("open removes what a failed setup left, but never a worktree with edits", function()
			vim.fn.mkdir(DEFAULT, "p")
			for _, case in ipairs({ { stdout = "", removed = true }, { stdout = " M init.lua\n", removed = false } }) do
				local calls = fake_git({
					["worktree list"] = { code = 128, stderr = "boom" },
					["worktree remove"] = { code = 0 },
				})
				status = { code = 0, stdout = case.stdout }
				local result, message

				worktree.open(
					"/home/dev/code/repo.nvim",
					"abcdef0123456789abcdef0123456789abcdef01",
					{ repo_full_name = "owner/repo" },
					nil,
					nil,
					function(dir, err)
						result, message = dir, err
					end
				)

				assert.is_nil(result)
				assert.is_not_nil(message)
				assert.equal(case.removed, ran(calls.calls, "remove"))
			end
		end)

		describe("with a custom create and remove", function()
			local root, head = "/home/dev/code/repo.nvim", "abcdef0123456789abcdef0123456789abcdef01"
			local calls, removed, finish_create, cfg, created

			before_each(function()
				calls = fake_git({})
				removed = {}
				created = tmp .. "/worktrees/pr-1"
				vim.fn.mkdir(created, "p")
				cfg = {
					create = function(_, done)
						finish_create = done
					end,
					remove = function(ctx, done)
						table.insert(removed, ctx.dir)
						done()
					end,
				}
			end)

			it("uses the returned path and keeps the claim until it is removed", function()
				local ctx = assert(worktree.claim(root, head, nil, cfg))
				local name = ctx.dir
				local result
				worktree.ensure(ctx, cfg, nil, function(dir)
					result = dir
				end)
				finish_create(created .. "/")
				vim.wait(0)

				assert.equal(created, result)
				assert.equal(name .. "-2", worktree.claim(root, head, nil, cfg).dir)

				worktree.discard(root, result)
				vim.wait(0)
				assert.same({ created }, removed)
				assert.equal(name, worktree.claim(root, head, nil, cfg).dir)
				assert.same({}, calls.calls)
			end)

			it("removes a worktree that is created after the diff was closed", function()
				local ctx = assert(worktree.claim(root, head, nil, cfg))
				local name = ctx.dir
				local completed = false
				local handle = worktree.ensure(ctx, cfg, nil, function()
					completed = true
				end)

				handle.cancel()
				worktree.discard(root, ctx.dir)
				assert.same({}, removed)
				assert.equal(name .. "-2", worktree.claim(root, head, nil, cfg).dir)

				finish_create(created)
				vim.wait(0)
				assert.is_false(completed)
				assert.same({ created }, removed)
				assert.equal(name, worktree.claim(root, head, nil, cfg).dir)
			end)

			it("removes nothing when create failed", function()
				local ctx = assert(worktree.claim(root, head, nil, cfg))
				local name = ctx.dir
				local result, message
				worktree.ensure(ctx, cfg, nil, function(dir, err)
					result, message = dir, err
				end)
				finish_create(nil, "branch already exists\n")
				vim.wait(0)
				worktree.discard(root, ctx.dir)
				vim.wait(0)

				assert.is_nil(result)
				assert.equal("branch already exists", message)
				assert.same({}, removed)
				assert.same({}, calls.calls)
				assert.equal(name, worktree.claim(root, head, nil, cfg).dir)
			end)
		end)

		it("cancels recreation during removal or fallback pruning", function()
			local stage, calls, pending, cancelled
			stub(core_git, "run", function(args, _, on_done)
				table.insert(calls, args[4])
				if args[4] == stage then
					pending = on_done
				else
					on_done({ code = args[4] == "remove" and 128 or 0, stdout = "", stderr = "" })
				end
				return {
					cancel = function()
						assert.equal(stage, args[4])
						cancelled = true
					end,
				}
			end)

			for _, current in ipairs({ "remove", "prune" }) do
				stage, calls, pending, cancelled = current, {}, nil, false
				local completed = false
				vim.fn.mkdir(CACHE .. "/repo/pr-1", "p")

				local handle = worktree.ensure(
					{
						repo_root = "/home/dev/code/repo.nvim",
						head_sha = "abcdef0123456789abcdef0123456789abcdef01",
						dir = CACHE .. "/repo/pr-1",
					},
					nil,
					nil,
					function()
						completed = true
					end
				)

				handle.cancel()
				assert.is_true(cancelled)
				assert(pending)({ code = 0, stdout = "", stderr = "" })
				assert.is_false(completed)
				assert.same(stage == "remove" and { "list", "remove" } or { "list", "remove", "prune" }, calls)
			end
		end)
	end)
end)
