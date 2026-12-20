---@brief Send pull request review context to the kimchi.nvim terminal.
--- Enabled through `integrations.kimchi` in the atlas config. kimchi.nvim is only
--- required at send time, so atlas stays fully functional without it.
---@module 'atlas.integrations.kimchi'
local checkout = require("atlas.core.git.checkout")
local config = require("atlas.config")
local git = require("atlas.core.git")
local notify = require("atlas.core.notify")

local M = {}

local MAX_DIFF_LINES = 1500

local ACTION_IDS = { "kimchi_ask_mr", "kimchi_ask_file" }

-- tabpage -> { root, base_revision, head_revision, path } of the diff session shown there.
local tracked = {}
local augroup = nil

-- ===========================================================================
-- Session tracking
-- ===========================================================================

---@param data table|nil `AtlasDiffOpened` / `AtlasDiffFileChanged` / `AtlasDiffClosed` event data
---@param remove boolean|nil Drop the tracked session instead of updating it.
local function track_session(data, remove)
	if type(data) ~= "table" or type(data.tabpage) ~= "number" then
		return
	end
	if remove then
		tracked[data.tabpage] = nil
		return
	end
	local session = tracked[data.tabpage] or {}
	if data.root then
		session.root = data.root
	end
	if data.base_revision then
		session.base_revision = data.base_revision
	end
	if data.head_revision then
		session.head_revision = data.head_revision
	end
	if data.path then
		session.path = data.path
	end
	tracked[data.tabpage] = session
end

---@param buf integer|nil
---@return table|nil session Tracked diff session whose tab shows this buffer.
local function session_for_buf(buf)
	if buf == nil then
		return nil
	end
	for tabpage, session in pairs(tracked) do
		if vim.api.nvim_tabpage_is_valid(tabpage) then
			for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
				if vim.api.nvim_win_get_buf(win) == buf then
					return session
				end
			end
		end
	end
	return nil
end

function M.track_sessions()
	if augroup then
		return
	end
	augroup = vim.api.nvim_create_augroup("AtlasIntegrationsKimchi", { clear = true })
	for _, pattern in ipairs({ "AtlasDiffOpened", "AtlasDiffFileChanged", "AtlasDiffClosed" }) do
		vim.api.nvim_create_autocmd("User", {
			group = augroup,
			pattern = pattern,
			callback = function(args)
				track_session(args.data, pattern == "AtlasDiffClosed")
			end,
		})
	end
end

-- ===========================================================================
-- Diff loading
-- ===========================================================================

---@param args string[] Arguments passed to `git`.
---@param label string Command description used in error messages.
---@param on_done fun(output: string|nil, err: string|nil)
local function run_diff(args, label, on_done)
	git.run(args, { text = true }, function(res)
		if res.code ~= 0 then
			local stderr = vim.trim(res.stderr or "")
			on_done(nil, stderr ~= "" and (label .. " failed: " .. stderr) or (label .. " failed"))
			return
		end
		on_done(res.stdout or "", nil)
	end)
end

-- Mirrors atlas diff semantics: `git merge-base base head` first, then a diff
-- from that merge base to head, so the payload matches the reviewed diff even
-- when the target branch moved ahead.
---@param root string
---@param base string
---@param head string
---@param path string|nil Restrict the diff to one file.
---@param on_done fun(numstat: string|nil, patch: string|nil, err: string|nil)
local function load_diff(root, base, head, path, on_done)
	git.run({ "-C", root, "merge-base", base, head }, { text = true }, function(res)
		if res.code ~= 0 then
			on_done(nil, nil, "Unable to find a merge base for this pull request")
			return
		end
		local from = vim.trim(res.stdout or "")
		local range = { from, head }
		if path then
			vim.list_extend(range, { "--", path })
		end
		run_diff(
			vim.list_extend({ "-C", root, "diff", "--numstat" }, range),
			"git diff --numstat",
			function(numstat, err)
				if err then
					on_done(nil, nil, err)
					return
				end
				run_diff(vim.list_extend({ "-C", root, "diff" }, range), "git diff", function(patch, patch_err)
					on_done(numstat, patch, patch_err)
				end)
			end
		)
	end)
end

-- ===========================================================================
-- Payload
-- ===========================================================================

---@param pr PullRequest
---@return string
local function pr_label(pr)
	return pr.provider == "gitlab" and "MR" or "PR"
end

---@param numstat string Raw `git diff --numstat` output.
---@return string[] entries One `- path (+added / -deleted)` line per file.
local function file_list(numstat)
	local entries = {}
	for line in numstat:gmatch("[^\r\n]+") do
		local added, deleted, path = line:match("^(%S+)%s+(%S+)%s+(.+)$")
		if added and path then
			local counts = (added == "-" and deleted == "-") and "binary" or ("+" .. added .. " / -" .. deleted)
			entries[#entries + 1] = "- " .. path .. " (" .. counts .. ")"
		end
	end
	return entries
end

---@param patch string
---@return string
local function apply_cap(patch)
	local lines = vim.split(vim.trim(patch), "\n", { plain = true })
	if #lines <= MAX_DIFF_LINES then
		return patch
	end
	local kept = {}
	for index = 1, MAX_DIFF_LINES do
		kept[index] = lines[index]
	end
	kept[#kept + 1] = string.format("(diff truncated: showing first %d of %d lines)", MAX_DIFF_LINES, #lines)
	return table.concat(kept, "\n")
end

---@param pr PullRequest
---@param details PullRequestDetails|nil
---@param numstat string|nil Raw `git diff --numstat` output.
---@param patch string|nil Unified diff.
---@return string
function M.build_payload(pr, details, numstat, patch)
	local lines = {
		"Context for a code review question:",
		"Title: " .. (pr.title or ""),
		string.format("%s: %s (%s)", pr_label(pr), tostring(pr.id or ""), pr.state or ""),
		"URL: " .. ((pr.link and pr.link.html) or ""),
	}
	local author = pr.author and (pr.author.name or pr.author.username) or nil
	if author then
		lines[#lines + 1] = "Author: " .. author
	end
	local source = pr.source and pr.source.branch or ""
	local destination = pr.destination and pr.destination.branch or ""
	if source ~= "" and destination ~= "" then
		lines[#lines + 1] = "Branch: " .. source .. " -> " .. destination
	end

	local description = details and details.description
	if type(description) == "string" and vim.trim(description) ~= "" then
		lines[#lines + 1] = ""
		lines[#lines + 1] = "Description:"
		lines[#lines + 1] = description
	end

	local files = type(numstat) == "string" and file_list(numstat) or {}
	if #files > 0 then
		lines[#lines + 1] = ""
		lines[#lines + 1] = "Changed files (" .. #files .. "):"
		vim.list_extend(lines, files)
	end

	if type(patch) == "string" and vim.trim(patch) ~= "" then
		lines[#lines + 1] = ""
		lines[#lines + 1] = "Unified diff (old on the left, new on the right):"
		lines[#lines + 1] = apply_cap(patch)
	end

	return table.concat(lines, "\n")
end

-- ===========================================================================
-- Send
-- ===========================================================================

-- Mirror of kimchi.nvim's internal term_cfg, built from its public get_config().
---@return table
local function term_config()
	local ok, kimchi = pcall(require, "kimchi")
	local cfg = ok and type(kimchi.get_config) == "function" and kimchi.get_config() or nil
	if type(cfg) ~= "table" then
		return {}
	end
	return vim.tbl_extend("force", cfg.terminal or {}, {
		binary_path = cfg.binary_path,
		binary_args = cfg.binary_args or {},
		escape = cfg.keymaps and cfg.keymaps.escape,
	})
end

---@param payload string
---@return boolean sent
local function send_to_kimchi(payload)
	local ok, terminal = pcall(require, "kimchi.terminal")
	if not ok or type(terminal) ~= "table" or type(terminal.send) ~= "function" then
		notify.error("kimchi.nvim is not available. Install it to use the Kimchi integration.")
		return false
	end
	local cfg = term_config()
	if type(terminal.is_running) ~= "function" or not terminal.is_running() then
		if type(terminal.open) == "function" then
			terminal.open(cfg)
		end
	end
	terminal.send(payload, true)
	if type(terminal.focus) == "function" then
		terminal.focus(cfg)
	end
	return true
end

-- ===========================================================================
-- Ask
-- ===========================================================================

---@param pr PullRequest|nil
---@param details PullRequestDetails|nil
---@param scope "file"|"mr"
---@param buf integer|nil Buffer the action ran from; locates the tracked diff session.
---@param repo_path string|nil Local repository path from the custom action context.
---@param on_done fun(ok: boolean, message: string)|nil Custom action completion callback.
local function ask(pr, details, scope, buf, repo_path, on_done)
	local function report(ok, message)
		if on_done then
			on_done(ok, message)
		end
	end

	if type(pr) ~= "table" or pr.id == nil then
		notify.warn("No pull request selected")
		report(false, "No pull request selected")
		return
	end

	local session = session_for_buf(buf)
	local path = scope == "file" and (session and session.path or nil) or nil
	if scope == "file" and not path then
		notify.warn("Open the pull request diff view to ask Kimchi about a single file")
		report(false, "No file in view")
		return
	end

	local base = (session and session.base_revision) or (pr.destination and pr.destination.commit_hash) or nil
	local head = (session and session.head_revision) or (pr.source and pr.source.commit_hash) or nil
	if not base or base == "" or not head or head == "" then
		notify.warn("Pull request is missing base or head commits")
		report(false, "Missing commits")
		return
	end

	local function finish(root)
		if not root then
			notify.error(
				"Unable to find the local repository for "
					.. tostring(pr.repo_full_name or pr.id)
					.. ". Open the review in atlas first so the commits are fetched."
			)
			report(false, "No local repository")
			return
		end
		load_diff(root, base, head, path, function(numstat, patch, err)
			if err then
				notify.error(
					"Unable to build the diff. If this pull request was not reviewed yet, open it in atlas first.\n"
						.. err
				)
				report(false, err)
				return
			end
			local sent = send_to_kimchi(M.build_payload(pr, details, numstat, patch))
			report(sent, sent and "Sent to Kimchi" or "Kimchi send failed")
		end)
	end

	local root = session and session.root or repo_path
	if root then
		finish(root)
		return
	end
	checkout.resolve_repo_path_for_pr(pr, { require_existing = true }, function(resolved, _)
		finish(resolved)
	end)
end

-- ===========================================================================
-- Registration
-- ===========================================================================

local function register_actions()
	local pulls = config.options.pulls
	pulls.custom_actions = vim.tbl_filter(function(action)
		return not (type(action) == "table" and vim.list_contains(ACTION_IDS, action.id))
	end, pulls.custom_actions or {})
	table.insert(pulls.custom_actions, {
		id = "kimchi_ask_mr",
		label = "Ask Kimchi about this MR",
		run = function(pr, ctx, done)
			ask(pr, nil, "mr", nil, ctx and ctx.repo_path or nil, done)
		end,
	})
	table.insert(pulls.custom_actions, {
		id = "kimchi_ask_file",
		label = "Ask Kimchi about current file",
		run = function(pr, ctx, done)
			ask(pr, nil, "file", vim.api.nvim_get_current_buf(), ctx and ctx.repo_path or nil, done)
		end,
	})
end

local function register_keymaps(cfg)
	local entries = {}
	local buf = function(context)
		return (context and context.buf) or vim.api.nvim_get_current_buf()
	end
	if cfg.file_key then
		entries[#entries + 1] = {
			key = cfg.file_key,
			desc = "Kimchi: ask about current file",
			kimchi_integration = true,
			callback = function(context)
				ask(context and context.pr, context and context.details, "file", buf(context), nil, nil)
			end,
		}
	end
	if cfg.mr_key then
		entries[#entries + 1] = {
			key = cfg.mr_key,
			desc = "Kimchi: ask about this MR",
			kimchi_integration = true,
			callback = function(context)
				ask(context and context.pr, context and context.details, "mr", buf(context), nil, nil)
			end,
		}
	end
	if #entries == 0 then
		return
	end
	local keymaps = config.options.keymaps
	keymaps.pulls = keymaps.pulls or {}
	local custom = vim.tbl_filter(function(mapping)
		return type(mapping) ~= "table" or mapping.kimchi_integration ~= true
	end, keymaps.pulls.custom or {})
	vim.list_extend(custom, entries)
	keymaps.pulls.custom = custom
end

-- ===========================================================================
-- Setup
-- ===========================================================================

---@param cfg AtlasKimchiIntegrationConfig
---@return boolean enabled Whether the integration was registered.
function M.setup(cfg)
	if type(cfg) ~= "table" or cfg.enabled ~= true then
		return false
	end
	M.track_sessions()
	register_actions()
	register_keymaps(cfg)
	return true
end

return M
