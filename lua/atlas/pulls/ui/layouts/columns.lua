local icons = require("atlas.ui.shared.icons")
local presentation = require("atlas.pulls.ui.presentation")
local stack = require("atlas.pulls.providers.github.stack")
local utils = require("atlas.pulls.ui.layouts.utils")

local M = {}

local github_checks = {
	SUCCESS = "successful",
	FAILURE = "failed",
	ERROR = "failed",
	PENDING = "inprogress",
	EXPECTED = "inprogress",
}
local github_reviews = { APPROVED = "successful", CHANGES_REQUESTED = "failed" }
local azure_merge_states = {
	notSet = "unknown",
	queued = "inprogress",
	conflicts = "failed",
	succeeded = "successful",
	rejectedByPolicy = "failed",
	failure = "failed",
}

M.github = {
	{
		key = "name",
		name = "Title",
		min_width = 42,
		can_grow = true,
		---@param pr GitHubPullRequest
		value = function(pr, opts)
			return utils.title(pr, opts, "#", stack.indicator(pr.stack))
		end,
	},
	{ key = "conversation", name = icons.get("conversation"), min_width = 2, can_grow = false, value = utils.comments },
	{
		key = "review",
		name = icons.get("success"),
		min_width = 1,
		can_grow = false,
		---@param pr GitHubPullRequest
		value = function(pr)
			return utils.status_icon(github_reviews[pr.review_decision])
		end,
	},
	{
		key = "ci",
		name = icons.get("pipeline"),
		min_width = 1,
		can_grow = false,
		---@param pr GitHubPullRequest
		value = function(pr)
			return utils.status_icon(github_checks[(pr.check_status or ""):upper()])
		end,
	},
	{
		key = "merge",
		name = icons.get("merge", "actions"),
		min_width = 1,
		can_grow = false,
		---@param pr GitHubPullRequest
		value = function(pr)
			return utils.status_icon((presentation.github_merge_status(pr)))
		end,
	},
	{ key = "author", name = icons.get("user") .. " Author", min_width = 10, can_grow = false, value = utils.author },
	{
		key = "diff",
		name = icons.get("changes"),
		min_width = 5,
		max_width = 15,
		can_grow = false,
		---@param pr GitHubPullRequest
		value = function(pr)
			return utils.diff_stats(pr.lines_added or 0, pr.lines_removed or 0)
		end,
	},
	{ key = "updated", name = icons.get("updated"), min_width = 4, can_grow = false, value = utils.updated },
}

M.gitlab = {
	{
		key = "name",
		name = "Title",
		min_width = 42,
		can_grow = true,
		value = function(pr, opts)
			return utils.title(pr, opts, "!")
		end,
	},
	{ key = "conversation", name = icons.get("comment"), min_width = 2, can_grow = false, value = utils.comments },
	{ key = "review", name = icons.get("success"), min_width = 1, can_grow = false, value = utils.review },
	{
		key = "ci",
		name = icons.get("pipeline"),
		min_width = 1,
		can_grow = false,
		---@param pr GitLabPullRequest
		value = function(pr)
			return utils.status_icon(presentation.gitlab_pipeline_status(pr))
		end,
	},
	{
		key = "merge",
		name = icons.get("merge", "actions"),
		min_width = 1,
		can_grow = false,
		---@param pr GitLabPullRequest
		value = function(pr)
			return utils.status_icon(presentation.gitlab_merge_status(pr))
		end,
	},
	{ key = "author", name = icons.get("user") .. " Author", min_width = 10, can_grow = false, value = utils.author },
	{ key = "updated", name = icons.get("updated"), min_width = 4, can_grow = false, value = utils.updated },
}

M.bitbucket = {
	{
		key = "name",
		name = "Title",
		min_width = 42,
		can_grow = true,
		value = function(pr, opts)
			return utils.title(pr, opts, "#")
		end,
	},
	{
		key = "conversation",
		name = icons.get("comment"),
		min_width = 2,
		can_grow = false,
		value = function(pr)
			local count = pr.comments_count or 0
			return tostring(count), count == 0 and "AtlasTextMuted" or nil
		end,
	},
	{
		key = "tasks",
		name = icons.get("tasks"),
		min_width = 2,
		can_grow = false,
		---@param pr BitbucketPullRequest
		value = function(pr)
			local count = pr.tasks_count or 0
			return tostring(count), count == 0 and "AtlasTextMuted" or nil
		end,
	},
	{ key = "author", name = icons.get("user") .. " Author", min_width = 10, can_grow = false, value = utils.author },
	{ key = "review", name = icons.get("success"), min_width = 1, can_grow = false, value = utils.review },
	{ key = "updated", name = icons.get("updated"), min_width = 4, can_grow = false, value = utils.updated },
}

M.azure = {
	{
		key = "name",
		name = "Title",
		min_width = 42,
		can_grow = true,
		value = function(pr, opts)
			return utils.title(pr, opts, "!")
		end,
	},
	{
		key = "merge",
		name = icons.get("merge", "actions"),
		min_width = 1,
		can_grow = false,
		---@param pr AzurePullRequest
		value = function(pr)
			local merge, merge_hl = icons.get(azure_merge_states[pr.merge_status] or "unknown", "status")
			return merge, merge_hl or "AtlasTextMuted"
		end,
	},
	{ key = "review", name = icons.get("success"), min_width = 1, can_grow = false, value = utils.review },
	{ key = "author", name = icons.get("user") .. " Author", min_width = 10, can_grow = false, value = utils.author },
	{ key = "created", name = icons.get("created"), min_width = 4, can_grow = false, value = utils.created },
}

M.default = {
	{
		key = "name",
		name = "Title",
		min_width = 42,
		can_grow = true,
		value = function(pr, opts)
			return utils.title(pr, opts, "#")
		end,
	},
	{ key = "conversation", name = icons.get("conversation"), min_width = 2, can_grow = false, value = utils.comments },
	{ key = "author", name = icons.get("user") .. " Author", min_width = 10, can_grow = false, value = utils.author },
	{ key = "updated", name = icons.get("updated"), min_width = 4, can_grow = false, value = utils.updated },
}

return M
