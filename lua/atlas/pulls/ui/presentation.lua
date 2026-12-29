local M = {}

local highlights = require("atlas.ui.highlights")

---@param author AtlasUser|nil
---@return string
function M.author_name(author)
	if author == nil then
		return "Unknown"
	end
	if author.username and author.username ~= "" then
		return author.username
	end
	if author.name and author.name ~= "" then
		return author.name
	end
	return "Unknown"
end

---@param name string|nil
---@return string
function M.author_hl(name)
	if name == nil then
		return "AtlasTextMuted"
	end
	local lower = vim.trim(name):lower()
	if lower == "" or lower == "unknown" or lower == "none" then
		return "AtlasTextMuted"
	end
	return highlights.dynamic_for(lower) or "AtlasTextMuted"
end

---@param user AtlasUser|nil
---@return string
function M.user_handle(user)
	if user == nil then
		return "Unknown"
	end
	if user.username and user.username ~= "" then
		return user.username
	end
	return (user.name and user.name ~= "") and user.name or "Unknown"
end

---@param repo string|nil
---@return string
function M.repo_hl(repo)
	if repo == nil then
		return "AtlasTextMuted"
	end
	local lower = vim.trim(repo):lower()
	if lower == "" or lower == "none" then
		return "AtlasTextMuted"
	end
	return highlights.dynamic_for(lower) or "AtlasTextMuted"
end

---@param pr_state string|nil
---@return string
function M.pr_state_hl(pr_state)
	local lower = tostring(pr_state or ""):lower()
	if lower == "open" then
		return "AtlasPROpenChip"
	end
	if lower == "merged" then
		return "AtlasPRMergedChip"
	end
	if lower == "declined" then
		return "AtlasPRDeclinedChip"
	end
	if lower == "draft" then
		return "AtlasPRDraftChip"
	end
	return "AtlasTextMuted"
end

local gitlab_merge_states = {
	mergeable = "successful",
	can_be_merged = "successful",
	conflict = "failed",
	cannot_be_merged = "failed",
	ci_must_pass = "failed",
	discussions_not_resolved = "failed",
	blocked_status = "failed",
	merge_request_blocked = "failed",
	need_rebase = "failed",
	requested_changes = "failed",
	status_checks_must_pass = "failed",
	security_policy_violations = "failed",
	jira_association_missing = "failed",
	policies_denied = "failed",
	draft_status = "stopped",
	not_open = "stopped",
}

local gitlab_pipelines = {
	SUCCESS = "successful",
	FAILED = "failed",
	RUNNING = "inprogress",
	PREPARING = "inprogress",
	CANCELING = "inprogress",
	CREATED = "pending",
	PENDING = "pending",
	SCHEDULED = "pending",
	WAITING_FOR_RESOURCE = "pending",
	WAITING_FOR_CALLBACK = "pending",
	MANUAL = "manual",
	CANCELED = "canceled",
	SKIPPED = "skipped",
}

local github_merge_states = {
	CLEAN = { "successful", "Ready to merge" },
	HAS_HOOKS = { "successful", "Ready to merge" },
	UNSTABLE = { "warning", "Checks not passing" },
	BEHIND = { "warning", "Behind the base branch" },
	BLOCKED = { "failed", "Blocked" },
	DIRTY = { "failed", "Merge conflicts" },
}

---@param pr GitHubPullRequest
---@return string|nil status, string|nil label
function M.github_merge_status(pr)
	if pr.state == "draft" then
		return "stopped", "Draft"
	end
	local status = pr.state == "open" and github_merge_states[pr.merge_state]
	if status then
		return status[1], status[2]
	end
end

---@param pr GitLabPullRequest
---@return string|nil
function M.gitlab_merge_status(pr)
	local status = tostring(pr.detailed_merge_status or pr.merge_status or ""):lower()
	if status ~= "" then
		return gitlab_merge_states[status] or "inprogress"
	end
end

---@param pr GitLabPullRequest
---@return string|nil
function M.gitlab_pipeline_status(pr)
	return gitlab_pipelines[(pr.pipeline_status or ""):upper()]
end

return M
