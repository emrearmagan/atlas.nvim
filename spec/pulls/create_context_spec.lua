local context = require("atlas.pulls.editor.create.context")
local git = require("atlas.core.git")

---@param name string
---@param slug string|nil
---@param provider string|nil
---@return AtlasGitRemote
local function remote(name, slug, provider)
	local target
	if slug then
		provider = provider or "github"
		target = { provider = provider, host = provider .. ".com", repo_full_name = slug }
	end
	return { name = name, url = "https://example.com/" .. name, target = target }
end

---@param branch PullsCreateBranch
---@return string
local function ref_name(branch)
	return branch.remote.name .. "/" .. branch.branch
end

---@param repo { remotes: AtlasGitRemote[], head: string, branches: table<string, string[]>, default: string|nil, created: string|nil, tracking: table|nil }
local function use_repo(repo)
	stub(git, "repo_root", function(_, done)
		done("/repo")
	end)
	stub(git, "list_repository_remotes", function(_, done)
		done(repo.remotes)
	end)
	stub(git, "current_branch", function(_, done)
		done(repo.head)
	end)
	stub(git, "resolved_remotes", function(_, done)
		done({})
	end)
	stub(git, "branch_remotes", function(_, _, done)
		done(repo.tracking or {})
	end)
	stub(git, "default_branch", function(_, _, done)
		done(repo.default)
	end)
	stub(git, "created_from", function(_, _, done)
		done(repo.created)
	end)
	stub(git, "list_remote_branches", function(_, names, done)
		local branches = {}
		for _, name in ipairs(names) do
			branches[name] = repo.branches[name] or {}
		end
		done(branches)
	end)
end

---@return PullsCreateContext|nil, string|nil
local function load()
	local result, failure
	context.load(function(value, err)
		result, failure = value, err
	end)
	return result, failure
end

describe("pulls.editor.create.context", function()
	describe("load", function()
		it("uses the tracked remote as base and the pushed remote as head", function()
			use_repo({
				remotes = { remote("origin", "me/repo"), remote("upstream", "parent/repo"), remote("fork", "me/repo") },
				head = "feature",
				branches = { upstream = { "main", "feature" } },
				default = "main",
				tracking = { merge = "upstream", push = "fork" },
			})

			local value = assert(load())
			assert.equal("upstream/main", ref_name(value.base))
			assert.equal("fork/feature", ref_name(value.head))
			assert.is_true(value.has_upstream)
		end)

		it("uses the default branch even when it is not fetched", function()
			use_repo({
				remotes = { remote("origin", "me/repo") },
				head = "feature",
				branches = { origin = { "feat/x", "main" } },
				default = "dev",
			})

			local value = assert(load())
			assert.equal("origin/dev", ref_name(value.base))
			assert.is_false(value.has_upstream)
		end)

		it("skips the head branch in the same repository", function()
			use_repo({
				remotes = { remote("origin", "me/repo") },
				head = "main",
				branches = { origin = { "develop", "main" } },
				default = "main",
			})
			assert.equal("origin/develop", ref_name(assert(load()).base))
		end)

		it("picks from all branches when no usual branch is fetched", function()
			use_repo({
				remotes = { remote("origin", "me/repo") },
				head = "trunk",
				branches = { origin = { "release", "trunk" } },
				default = "trunk",
			})
			assert.equal("origin/release", ref_name(assert(load()).base))
		end)

		it("uses the branch the head was created from in the same repository", function()
			use_repo({
				remotes = { remote("origin", "me/repo") },
				head = "feature",
				branches = { origin = { "dev", "main" } },
				default = "main",
				created = "origin/dev",
			})

			assert.equal("origin/dev", ref_name(assert(load()).base))
		end)

		it("keeps the default branch for forks", function()
			use_repo({
				remotes = { remote("origin", "me/repo"), remote("upstream", "parent/repo") },
				head = "feature",
				branches = { upstream = { "dev", "main" } },
				default = "main",
				created = "dev",
				tracking = { merge = "upstream" },
			})
			assert.equal("upstream/main", ref_name(assert(load()).base))
		end)

		it("rejects remotes without a supported provider or on different providers", function()
			use_repo({ remotes = { remote("mirror") }, head = "feature", branches = {} })
			assert.equal("No supported Git remote found", select(2, load()))

			use_repo({
				remotes = { remote("origin", "me/repo"), remote("upstream", "parent/repo", "gitlab") },
				head = "feature",
				branches = {},
				tracking = { merge = "upstream" },
			})
			assert.matches("point to different providers", assert(select(2, load())), 1, true)
		end)
	end)

	describe("load_branches", function()
		local origin, upstream = remote("origin", "me/repo"), remote("upstream", "parent/repo")
		local remotes = { origin, upstream, remote("mirror", "me/repo", "gitlab"), remote("unsupported") }

		---@param base PullsCreateBranch
		---@return string[]
		local function options(base)
			use_repo({
				remotes = remotes,
				head = "feature",
				branches = { origin = { "feature", "main" }, upstream = { "dev", "feature" }, mirror = { "main" } },
			})
			local result
			context.load_branches({
				root = "/repo",
				head = { remote = origin, branch = "feature" },
				base = base,
				has_upstream = true,
			}, function(value)
				result = vim.tbl_map(ref_name, assert(value))
			end)
			return result
		end

		it("lists branches of remotes on the same provider without the head branch", function()
			assert.same(
				{ "origin/main", "upstream/dev", "upstream/feature" },
				options({ remote = upstream, branch = "dev" })
			)
		end)

		it("keeps a base that is not fetched", function()
			assert.same(
				{ "upstream/main", "origin/main", "upstream/dev", "upstream/feature" },
				options({ remote = upstream, branch = "main" })
			)
		end)
	end)
end)
