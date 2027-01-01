local git = require("atlas.core.git")
local requests = require("atlas.core.requests")

local M = {}

local BASE_BRANCHES = { "main", "master", "dev", "develop" }

---@class PullsCreateBranch
---@field remote AtlasGitRemote
---@field branch string

---@class PullsCreateContext
---@field root string
---@field head PullsCreateBranch
---@field base PullsCreateBranch
---@field has_upstream boolean

---@param left AtlasTarget
---@param right AtlasTarget
---@return boolean
local function same_host(left, right)
	return left.provider == right.provider and left.host == right.host
end

---@param remotes AtlasGitRemote[]
---@param pushed string|nil
---@return AtlasGitRemote
local function head_remote(remotes, pushed)
	local origin
	for _, remote in ipairs(remotes) do
		if remote.name == pushed then
			return remote
		end
		if remote.name == "origin" then
			origin = remote
		end
	end
	return origin or remotes[1]
end

--- Order: the branch the head was created from (same repository only), the default branch,
--- main/master/dev/develop, then any other branch of the base remote.
---@param branches string[] branches of the base remote
---@param created string|nil
---@param default string|nil
---@param head string
---@param same_repository boolean
---@return string|nil
local function base_branch(branches, created, default, head, same_repository)
	local usable = {}
	for _, branch in ipairs(branches) do
		usable[branch] = not (same_repository and branch == head)
	end
	if same_repository and created and usable[created] then
		return created
	end
	if default and not (same_repository and default == head) then
		return default
	end
	for _, branch in ipairs(BASE_BRANCHES) do
		if usable[branch] then
			return branch
		end
	end
	for _, branch in ipairs(branches) do
		if usable[branch] then
			return branch
		end
	end
	return default
end

---Whether the head lives in the base repository. A head without a supported target is treated as the same repository.
---@param head AtlasGitRemote
---@param base AtlasGitRemote
---@return boolean
function M.same_repository(head, base)
	return not head.target or not base.target or head.target.repo_full_name == base.target.repo_full_name
end

---@param on_done fun(context: PullsCreateContext|nil, err: string|nil)
---@return AtlasRequestScope
function M.load(on_done)
	local scope = requests.new()
	scope.run(function(done)
		return git.repo_root(nil, done)
	end, function(root, root_err)
		if root_err then
			on_done(nil, root_err)
			return
		end
		scope.all({
			remotes = function(done)
				return git.list_repository_remotes(root, done)
			end,
			head = function(done)
				return git.current_branch(root, done)
			end,
			resolved = function(done)
				return git.resolved_remotes(root, done)
			end,
		}, function(repo, repo_errors)
			local repo_err = repo_errors.remotes or repo_errors.head
			if repo_err then
				on_done(nil, repo_err)
				return
			end
			scope.run(function(done)
				return git.branch_remotes(root, repo.head, done)
			end, function(tracking, tracking_err)
				if tracking_err then
					on_done(nil, tracking_err)
					return
				end
				tracking = tracking or {}
				local base = git.select_base_remote(repo.remotes, repo.resolved, tracking.merge)
				if not base then
					on_done(nil, "No supported Git remote found")
					return
				end
				local head = head_remote(repo.remotes, tracking.push)
				if head.target and not same_host(head.target, base.target) then
					local message = "Head remote '%s' and base remote '%s' point to different providers"
					on_done(nil, message:format(head.name, base.name))
					return
				end

				scope.all({
					created = function(done)
						return git.created_from(root, repo.head, done)
					end,
					default = function(done)
						return git.default_branch(root, base.name, done)
					end,
					branches = function(done)
						return git.list_remote_branches(root, { base.name }, done)
					end,
				}, function(values, errors)
					if errors.branches then
						on_done(nil, errors.branches)
						return
					end
					local created = values.created and values.created:gsub("^" .. vim.pesc(base.name .. "/"), "")
					local same_repository = M.same_repository(head, base)
					local branch =
						base_branch(values.branches[base.name], created, values.default, repo.head, same_repository)
					if not branch then
						on_done(nil, errors.default or ("No base branches found for " .. base.name))
						return
					end
					on_done({
						root = root,
						head = { remote = head, branch = repo.head },
						base = { remote = base, branch = branch },
						has_upstream = tracking.merge ~= nil,
					})
				end)
			end)
		end)
	end)
	return scope
end

---@param context PullsCreateContext
---@param on_done fun(options: PullsCreateBranch[]|nil, err: string|nil)
---@return AtlasRequestScope
function M.load_branches(context, on_done)
	local head, base = context.head, context.base
	local base_target = base.remote.target --[[@as AtlasTarget]]
	local scope = requests.new()
	scope.run(function(done)
		return git.list_repository_remotes(context.root, done)
	end, function(remotes, err)
		if not remotes then
			on_done(nil, err)
			return
		end
		remotes = vim.tbl_filter(function(remote)
			return remote.target ~= nil and same_host(remote.target, base_target)
		end, remotes)
		local names = vim.tbl_map(function(remote)
			return remote.name
		end, remotes)
		scope.run(function(done)
			return git.list_remote_branches(context.root, names, done)
		end, function(branches, list_err)
			if not branches then
				on_done(nil, list_err)
				return
			end
			local options = {}
			local has_base = false
			for _, remote in ipairs(remotes) do
				for _, branch in ipairs(branches[remote.name]) do
					if remote.name ~= head.remote.name or branch ~= head.branch then
						table.insert(options, { remote = remote, branch = branch })
						has_base = has_base or (remote.name == base.remote.name and branch == base.branch)
					end
				end
			end
			if not has_base and not (M.same_repository(head.remote, base.remote) and base.branch == head.branch) then
				table.insert(options, 1, base)
			end
			on_done(options, nil)
		end)
	end)
	return scope
end

return M
