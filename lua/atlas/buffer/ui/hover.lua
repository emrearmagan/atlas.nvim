local border = require("atlas.ui.border")
local resolver = require("atlas.core.keymaps")
local utils = require("atlas.ui.shared.utils")

local M = {}

---@param title string
---@param details (string|nil)[]
---@param target AtlasTarget
---@param item PullRequest|Issue|nil
local function open(title, details, target, item)
	local parts = vim.tbl_filter(function(part)
		return part ~= nil and part ~= ""
	end, details)
	local buf, win = vim.lsp.util.open_floating_preview({ title, table.concat(parts, "  ") }, "markdown", {
		border = border.get(),
		focus_id = "atlas-hover",
		max_width = 80,
	})

	local keymap = resolver.resolve("ui.select")
	if not keymap then
		return
	end

	for _, lhs in ipairs(keymap.key) do
		vim.keymap.set("n", lhs, function()
			vim.api.nvim_win_close(win, true)
			require("atlas.commands.open").open_target(target, item)
		end, { buffer = buf, nowait = true, silent = true, desc = keymap.desc })
	end
end

---@param user AtlasUser|nil
---@return string|nil
local function name(user)
	return user and (user.username ~= "" and user.username or user.name) or nil
end

---Focuses the preview already open for `buf`.
---@param buf integer
---@return boolean focused
function M.focus(buf)
	for _, win in ipairs(vim.api.nvim_list_wins()) do
		if vim.w[win]["atlas-hover"] == buf then
			vim.api.nvim_set_current_win(win)
			return true
		end
	end
	return false
end

---@param pr PullRequest
---@param target AtlasTarget
function M.pullrequest(pr, target)
	local id = (pr.provider == "gitlab" and "!" or "#") .. pr.id
	open(
		"**" .. id .. "** " .. pr.title,
		{ pr.state, name(pr.author), "updated " .. utils.relative_time(pr.updated_on) },
		target,
		pr
	)
end

---@param issue Issue
---@param target AtlasTarget
function M.issue(issue, target)
	open(
		"**" .. issue.key .. "** " .. issue.title,
		{ issue.status, name(issue.assignee) or "Unassigned", "updated " .. utils.relative_time(issue.updated_at) },
		target,
		issue
	)
end

---@param commit AtlasGitCommit
---@param target AtlasTarget
function M.commit(commit, target)
	local subject = vim.split(commit.message, "\n", { plain = true })[1]
	open("**" .. commit.hash:sub(1, 8) .. "** " .. subject, { commit.author, utils.format_date(commit.date) }, target)
end

return M
