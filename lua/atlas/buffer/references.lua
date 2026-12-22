local config = require("atlas.config")
local context = require("atlas.buffer.context")
local hover = require("atlas.buffer.ui.hover")
local notify = require("atlas.core.notify")
local providers = require("atlas.providers")
local utils = require("atlas.core.utils")

local M = {}

---@return string|nil
local function at_cursor()
	local word = vim.fn.expand("<cWORD>")
	local url = word:match("https?://[^%s%)%]>\"'`]+")
	if url then
		return (url:gsub("[.,;:!?]+$", ""))
	end

	local key = word:match("%u[%u%d_]*%-%d+")
	if key and config.provider_options("jira") then
		return key
	end

	local reference = word:match("[%w_.-]+/[%w_./-]+#%d+") or word:match("[#!]%d+")
	if reference then
		return reference
	end

	local hash = word:match("^%W*(%x+)%W*$")
	if hash and utils.looks_like_commit_hash(hash) then
		return hash
	end
end

---@param target AtlasTarget
---@param item PullRequest|Issue|nil
---@param err string|nil
local function show_item(target, item, err)
	notify.clear()
	if not item then
		notify.warn(err or "Nothing to show under the cursor", { vim_notify = true })
	elseif target.entity == "pr" then
		---@cast item PullRequest
		hover.pullrequest(item, target)
	else
		---@cast item Issue
		hover.issue(item, target)
	end
end

---@param value string
---@param repository AtlasTarget|nil References like #12 resolve against this repository.
---@param root string|nil Git root of the buffer, for commit hashes.
local function show(value, repository, root)
	providers.find(value, { repository = repository }, function(target, err, reference_repository)
		if not target then
			notify.warn(err or "Nothing to show under the cursor", { vim_notify = true })
			return
		end

		if target.entity == "commit" and root then
			require("atlas.core.git").branch_commits(root, target.id .. "^!", function(commits, commit_err)
				if commits and commits[1] then
					hover.commit(commits[1], target)
				else
					notify.warn(commit_err or "Commit not found", { vim_notify = true })
				end
			end)
			return
		end

		local configured = config.provider_options(target.provider) ~= nil
		local previewable = target.entity == "pr" or target.entity == "issue"
		if not configured or not previewable then
			notify.info("Nothing to show under the cursor", { vim_notify = true })
			return
		end

		notify.loading("Loading preview...")
		providers.find_item(value, reference_repository, show_item)
	end)
end

---@param buf integer
---@return boolean shown
function M.hover(buf)
	if hover.focus(buf) then
		return true
	end

	local value = at_cursor()
	if not value then
		return false
	end

	local file = context.file(buf)
	if not file then
		show(value, nil, nil)
		return true
	end
	context.repository(file.root, function(repository)
		show(value, repository, file.root)
	end)
	return true
end

return M
