-- Some helper functions for when lsp is enabled
local config = require("atlas.config")
local git_diff = require("atlas.core.git.diff")
local notify = require("atlas.core.notify")
local utils = require("atlas.core.utils")
local worktree = require("atlas.core.git.worktree")

local M = {}

---@class AtlasDiffFile
---@field edited boolean|nil

---@param range AtlasDiffRange
---@param pr PullRequest|nil
---@param force boolean|nil
---@param on_done fun(root: string|nil, err: string|"stale"|nil)
---@return { cancel: fun() }|nil
function M.open(range, pr, force, on_done)
	return worktree.open(range.root, range.head_revision, pr, config.options.pulls.worktree, force, function(dir, err)
		if not dir and err ~= "stale" then
			notify.warn("LSP worktree unavailable: " .. err)
		end
		on_done(dir, err)
	end)
end

---@param buf integer
function M.setup_buffer(buf)
	-- Keep the filename and buftype so the user's LSP can attach.
	vim.b[buf].atlas_diff = true
	vim.bo[buf].buflisted = false
	vim.bo[buf].bufhidden = "hide"
	vim.bo[buf].swapfile = false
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
	if buf then
		M.setup_buffer(buf)
	end
	return buf
end

---@param root string
---@return integer[]
function M.unsaved_buffers(root)
	return vim.tbl_filter(function(buf)
		return vim.api.nvim_buf_is_loaded(buf)
			and vim.bo[buf].modified
			and utils.relative_path(root, vim.api.nvim_buf_get_name(buf)) ~= nil
	end, vim.api.nvim_list_bufs())
end

---@param root string
function M.save(root)
	for _, buf in ipairs(M.unsaved_buffers(root)) do
		vim.api.nvim_buf_call(buf, function()
			vim.cmd("silent write")
		end)
	end
end

---@param root string
---@return boolean
function M.has_edits(root)
	return #M.unsaved_buffers(root) > 0 or worktree.is_dirty(root, config.options.pulls.worktree)
end

---@param root string
---@param on_done fun(files: AtlasDiffFile[]|nil, err: string|nil)
---@return { cancel: fun() }
function M.edits(root, on_done)
	local links = {}
	for _, entry in ipairs(config.options.pulls.worktree.link or {}) do
		links[(vim.trim(entry):gsub("/+$", ""))] = true
	end
	return git_diff.load(root, "HEAD", nil, function(result, err)
		if not result then
			on_done(nil, err)
			return
		end
		on_done(vim.tbl_filter(function(file)
			return not links[file.path]
		end, result.files))
	end)
end

---@param repo_root string
---@param root string
---@param discard boolean|nil
function M.close(repo_root, root, discard)
	if not discard and M.has_edits(root) then
		worktree.release(root)
		return
	end

	-- Clear file buffers before removing their checkout.
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if utils.relative_path(root, vim.api.nvim_buf_get_name(buf)) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
	end
	worktree.discard(repo_root, root)
end

return M
