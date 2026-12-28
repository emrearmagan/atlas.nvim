local M = {}

local presentation = require("atlas.pulls.ui.presentation")
local icons = require("atlas.ui.shared.icons")
local utils = require("atlas.ui.shared.utils")

local function add(rows, label, value, hl_group)
	if value == nil or value == "" then
		return
	end
	rows[#rows + 1] = { label, tostring(value), hl_group or "AtlasTextMuted" }
end

local function status_value(kind, label)
	local icon, hl_group = icons.get(kind, "status")
	return (icon ~= "" and (icon .. " ") or "") .. label, hl_group
end

local function generic_rows(pr)
	local state = pr.state
	local author = presentation.user_handle(pr.author)
	local repo = pr.repo_full_name
	local branch = pr.source.branch .. " → " .. pr.destination.branch
	return {
		{ "State", state, presentation.pr_state_hl(state) },
		{ "Author", author, presentation.author_hl(author) },
		{ "Repo", repo ~= "" and repo or "-", repo ~= "" and presentation.repo_hl(repo) or "AtlasTextMuted" },
		{ "Branch", branch, "AtlasTextMuted" },
		{ "Comments", tostring(pr.comments_count), "AtlasTextMuted" },
		{ "Created", utils.relative_time(pr.created_on), "AtlasTextMuted" },
		{ "Updated", utils.relative_time(pr.updated_on), "AtlasTextMuted" },
	}
end

local function github_rows(pr)
	---@cast pr GitHubPullRequest
	local rows = {}
	local review = {
		APPROVED = "successful",
		CHANGES_REQUESTED = "failed",
		REVIEW_REQUIRED = "inprogress",
	}
	local review_status = review[tostring(pr.review_decision or ""):upper()]
	if review_status then
		local value, hl_group = icons.get(review_status, "status")
		add(rows, "Review", value, hl_group)
	end

	local build = {
		SUCCESS = "successful",
		FAILURE = "failed",
		ERROR = "failed",
		PENDING = "inprogress",
		EXPECTED = "inprogress",
	}
	local build_status = pr.check_status and build[pr.check_status:upper()] or nil
	if build_status then
		local value, hl_group = icons.get(build_status, "status")
		add(rows, "Build", value, hl_group)
	end

	local merge_status, merge_label = presentation.github_merge_status(pr)
	if merge_status then
		add(rows, "Merge", status_value(merge_status, merge_label))
	end

	if pr.auto_merge_method then
		local icon, hl_group = icons.get("auto_merge", "actions")
		add(rows, "Auto-merge", icon .. " " .. pr.auto_merge_method:lower(), hl_group)
	end

	if pr.lines_added ~= nil or pr.lines_removed ~= nil then
		add(rows, "Changes", string.format("+%d / -%d", pr.lines_added or 0, pr.lines_removed or 0))
	end
	return rows
end

local function gitlab_rows(pr)
	---@cast pr GitLabPullRequest
	local rows = {}
	local build_status = presentation.gitlab_pipeline_status(pr)
	if build_status then
		local value, hl_group = icons.get(build_status, "status")
		add(rows, "Build", value, hl_group)
	end

	local merge_status = presentation.gitlab_merge_status(pr)
	if merge_status then
		local value, hl_group = icons.get(merge_status, "status")
		add(rows, "Merge", value, hl_group)
	end

	local reviewers = {}
	for _, reviewer in ipairs(pr.reviewers or {}) do
		local name = presentation.user_handle(reviewer)
		if name ~= "" then
			reviewers[#reviewers + 1] = "@" .. name
		end
	end
	add(rows, "Reviewers", table.concat(reviewers, ", "))
	return rows
end

local function bitbucket_rows(pr)
	---@cast pr BitbucketPullRequest
	local rows = {}
	local reviewers = pr.reviewers or {}
	if #reviewers > 0 then
		local approved, changes_requested = 0, 0
		for _, reviewer in ipairs(reviewers) do
			if reviewer.decision == "approved" then
				approved = approved + 1
			elseif reviewer.decision == "changes_requested" then
				changes_requested = changes_requested + 1
			end
		end

		local value, hl_group
		if changes_requested > 0 then
			value, hl_group = status_value("failed", "Changes requested")
		else
			local kind = approved == #reviewers and "successful" or "inprogress"
			value, hl_group = status_value(kind, string.format("%d/%d approved", approved, #reviewers))
		end
		add(rows, "Review", value, hl_group)
	end
	add(rows, "Tasks", tostring(pr.tasks_count or 0), "AtlasTextMuted")
	return rows
end

local function forge_rows(pr)
	local rows = {}
	local mergeable = pr.mergeable
	if mergeable ~= nil and pr.state ~= "draft" then
		local value, hl_group
		if mergeable then
			value, hl_group = status_value("successful", "Mergeable")
		else
			local icon
			icon, hl_group = icons.get("warning")
			value = icon .. " Not mergeable"
		end
		add(rows, "Merge", value, hl_group)
	end

	local reviewers = {}
	for _, reviewer in ipairs(pr.reviewers or {}) do
		local name = presentation.user_handle(reviewer)
		if name ~= "" then
			reviewers[#reviewers + 1] = "@" .. name
		end
	end
	add(rows, "Reviewers", table.concat(reviewers, ", "))

	if pr.lines_added ~= nil or pr.lines_removed ~= nil then
		add(rows, "Changes", string.format("+%d / -%d", pr.lines_added or 0, pr.lines_removed or 0))
	end
	return rows
end

local function azure_rows(pr)
	---@cast pr AzurePullRequest
	local rows = {}
	local merge = {
		notSet = "unknown",
		queued = "inprogress",
		conflicts = "failed",
		succeeded = "successful",
		rejectedByPolicy = "failed",
		failure = "failed",
	}
	add(rows, "Merge", icons.get(merge[pr.merge_status] or "unknown", "status"))

	local reviewers = {}
	local review = "inprogress"
	for _, reviewer in ipairs(pr.reviewers or {}) do
		reviewers[#reviewers + 1] = presentation.user_handle(reviewer)
		if reviewer.decision == "changes_requested" then
			review = "failed"
		elseif reviewer.decision == "approved" and review == "inprogress" then
			review = "successful"
		end
	end
	add(rows, "Review", icons.get(review, "status"))
	add(rows, "Reviewers", table.concat(reviewers, ", "))
	return rows
end

local provider_rows = {
	azure = azure_rows,
	github = github_rows,
	gitlab = gitlab_rows,
	bitbucket = bitbucket_rows,
	gitea = forge_rows,
	forgejo = forge_rows,
}

local function render(pr, rows)
	local id = tostring(pr.id)
	local marker = (pr.provider == "gitlab" or pr.provider == "azure") and "!" or "#"

	local lines = { string.format(" %s%s: %s", marker, id, pr.title), "" }
	---@type AtlasUIHighlight[]
	local highlights = {}
	if id ~= "" then
		table.insert(highlights, { line = 0, start_col = 2, end_col = 2 + #id, hl_group = "AtlasTextMuted" })
	end

	for _, row in ipairs(rows) do
		local line = #lines
		table.insert(lines, string.format(" %-10s %s", row[1] .. ":", row[2]))
		table.insert(highlights, { line = line, start_col = 1, end_col = 11, hl_group = "AtlasTextMuted" })
		table.insert(highlights, {
			line = line,
			start_col = 12,
			end_col = #lines[line + 1],
			hl_group = row[3],
		})
	end

	local width = 1
	for _, line in ipairs(lines) do
		width = math.max(width, vim.fn.strdisplaywidth(line))
	end
	lines[2] = " " .. ("━"):rep(math.max(1, width - 1))
	table.insert(highlights, { line = 1, start_col = 0, end_col = #lines[2], hl_group = "AtlasTextMuted" })

	return lines, highlights
end

---@param pr PullRequest
---@return string[], AtlasUIHighlight[]
function M.content(pr)
	local rows = generic_rows(pr)
	local extend = provider_rows[pr.provider]
	if extend then
		vim.list_extend(rows, extend(pr))
	end
	return render(pr, rows)
end

return M
