-- Some helper functions for when lsp is enabled
local config = require("atlas.config")
local notify = require("atlas.core.notify")
local utils = require("atlas.core.utils")
local worktree = require("atlas.core.git.worktree")

local M = {}

---@param buf integer
function M.protect(buf)
	-- Keep the filename and buftype so the user's LSP can attach.
	vim.b[buf].atlas_diff = true
	vim.bo[buf].buflisted = false
	vim.bo[buf].bufhidden = "hide"
	vim.bo[buf].swapfile = false
	vim.bo[buf].readonly = true
	vim.bo[buf].modifiable = false
end

---@param root string
---@param path string
---@return integer|nil
function M.file_buffer(root, path)
	local full_path = vim.fs.joinpath(root, path)
	-- A symlink's Git blob is its target path, not the target's contents.
	local stat = vim.uv.fs_lstat(full_path)
	if not stat or stat.type ~= "file" or not utils.relative_path(root, full_path) then
		return
	end

	local buf = vim.fn.bufadd(full_path)
	if not vim.api.nvim_buf_is_loaded(buf) and not pcall(vim.api.nvim_buf_call, buf, vim.cmd.edit) then
		return
	end
	return buf
end

---@param root string
---@param path string
---@return integer|nil
function M.load(root, path)
	local buf = M.file_buffer(root, path)
	if not buf or vim.bo[buf].modified then
		return
	end

	M.protect(buf)
	return buf
end

---@param range AtlasDiffRange
---@param pr PullRequest|nil
---@param on_done fun(root: string|nil)
---@return { cancel: fun() }|nil
function M.prepare(range, pr, on_done)
	local options = config.options.pulls.worktree
	local ctx, claim_err = worktree.claim(range.root, range.head_revision, pr, options)
	if not ctx then
		notify.warn("LSP worktree unavailable: " .. claim_err)
		on_done(nil)
		return nil
	end

	local handle = worktree.ensure(ctx, options, function(path, err)
		if not path then
			worktree.discard(range.root, ctx.dir)
			notify.warn("LSP worktree unavailable: " .. err)
		end
		on_done(path)
	end)
	return {
		cancel = function()
			handle.cancel()
			worktree.discard(range.root, ctx.dir)
		end,
	}
end

-- Clear file buffers before removing their checkout.
---@param repo_root string
---@param root string
function M.discard(repo_root, root)
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if not vim.bo[buf].modified and utils.relative_path(root, vim.api.nvim_buf_get_name(buf)) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
	end
	worktree.discard(repo_root, root)
end

return M
