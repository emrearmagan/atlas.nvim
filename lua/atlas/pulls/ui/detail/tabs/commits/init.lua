local M = {}

local utils = require("atlas.ui.shared.utils")
local icons = require("atlas.ui.shared.icons")
local spinner = require("atlas.ui.components.spinner")
local threads = require("atlas.ui.components.threads")
local notify = require("atlas.core.notify")
local request_scope = require("atlas.core.requests")
local detail = require("atlas.pulls.ui.detail.state")
local pipeline_api = require("atlas.pulls.pipelines")
local pipeline_utils = require("atlas.pulls.pipelines.utils")
local info = require("atlas.ui.popups.info")
local picker_format = require("atlas.ui.picker.format")
local help = require("atlas.ui.popups.help")
local resolver = require("atlas.core.keymaps")

local PADDING_X = 1
local MAX_STATUS_COMMITS = 5

---@class PullsCommitsTabState
---@field commits PullsCommit[]|"loading"|string|nil
---@field status_by_hash table<string, string>
---@field url_by_hash table<string, string>
---@field requests AtlasRequestScope
local state = {
	commits = nil,
	status_by_hash = {},
	url_by_hash = {},
	requests = request_scope.new(),
}

local function close_pin()
	if detail.win then
		info.close(detail.win)
	end
end

function M.reset()
	state.requests.cancel()
	state.requests = request_scope.new()
	close_pin()
	state.commits = nil
	state.status_by_hash = {}
	state.url_by_hash = {}
end

---@param commit PullsCommit
---@param width integer
---@return AtlasThreadItem
local function to_thread_item(commit, width)
	local message = tostring(commit.message or ""):gsub("\r\n", "\n")
	message = message:match("([^\n]+)") or message

	local author = (commit.author_nickname ~= "" and commit.author_nickname) or commit.author_name or "Unknown"
	local hash = tostring(commit.short_hash or commit.hash or ""):sub(1, 8)
	local when = utils.relative_time(commit.date)
	local content = author .. "  " .. when

	-- Pipeline status
	local pipeline_state = state.status_by_hash[commit.hash]
	if pipeline_state == "loading" then
		content = content .. "  " .. icons.get("inprogress", "status") .. " pipelines"
	elseif pipeline_state ~= nil and pipeline_state ~= "unknown" then
		content = content
			.. "  "
			.. icons.get(pipeline_state, "status")
			.. " "
			.. pipeline_utils.state_label(pipeline_state)
	end

	-- Truncate message to leave room for hash + icon + gaps
	local commit_icon, commit_icon_hl = icons.get("commit")
	local icon_width = vim.api.nvim_strwidth(commit_icon) + 1
	local hash_width = #hash + 2
	local max_msg = width - PADDING_X - icon_width - hash_width
	if max_msg > 0 and vim.api.nvim_strwidth(message) > max_msg then
		message = utils.truncate(message, max_msg, false)
	end

	return {
		icon = commit_icon,
		icon_hl = commit_icon_hl,
		author = message,
		author_hl = "Normal",
		right_text = { { hash, "AtlasTextMuted" } },
		content = content,
		meta = {
			pipeline_state = pipeline_state,
		},
		line_map = {
			commit = commit,
			pipeline_url = state.url_by_hash[commit.hash],
		},
	}
end

---@param pipelines PullsPipelineBackend|nil
---@param opts { force_refresh: boolean|nil }
---@param refresh fun()
local function load_statuses(pipelines, opts, refresh)
	if not pipelines or not pipelines.fetch_commit_status then
		return
	end
	local count = math.min(MAX_STATUS_COMMITS, #state.commits)
	for i = 1, count do
		local commit = state.commits[i]
		local hash = tostring(commit.hash or "")
		if hash ~= "" then
			state.status_by_hash[hash] = "loading"
			state.requests.run(function(done)
				return pipelines.fetch_commit_status(commit, opts, done)
			end, function(status, url, status_err)
				if status_err then
					state.status_by_hash[hash] = "unknown"
				else
					state.status_by_hash[hash] = status or "unknown"
					state.url_by_hash[hash] = url
				end
				refresh()
			end)
		end
	end
end

---@param pr PullRequest
---@param refresh fun()
---@param opts { force_refresh: boolean|nil }|nil
function M.on_select(pr, refresh, opts)
	opts = opts or {}

	local provider = detail.provider
	if not provider then
		return
	end
	local core = provider.capabilities.core
	local pipelines = pipeline_api.get(provider)

	local force_refresh = opts.force_refresh == true
	local should_fetch = force_refresh or (type(state.commits) ~= "table" and state.commits ~= "loading")
	if not should_fetch or not core.fetch_commits then
		return
	end

	local pr_id = tostring(pr.id or "")
	state.commits = "loading"
	state.requests.run(function(done)
		return core.fetch_commits(pr, opts, done)
	end, function(commits, err)
		if err then
			state.commits = tostring(err)
			notify.error(string.format("Failed to load commits for #%s", pr_id))
			refresh()
			return
		end

		state.commits = commits or {}

		-- Fetch statuses for the latest five commits.
		load_statuses(pipelines, opts, refresh)

		refresh()
	end)
end

---@param _pr PullRequest
---@param _details PullRequestDetails|nil
---@param width integer
---@return string[], table[], table<integer, table>|nil
function M.render(_pr, _details, width)
	local lines = {}
	local spans = {}
	local line_map = {}
	local commits = state.commits

	if commits == nil then
		return lines, spans, line_map
	end

	-- Loading
	if commits == "loading" then
		utils.push(lines, spans, spinner.with_text("Loading commits..."), "AtlasTextMuted", PADDING_X)
		return lines, spans, line_map
	end

	-- Error
	if type(commits) == "string" then
		utils.push(lines, spans, commits, "AtlasLogError", PADDING_X)
		return lines, spans, line_map
	end

	-- Empty
	if #commits == 0 then
		utils.push(lines, spans, "No commits yet.", "AtlasTextMuted", PADDING_X)
		return lines, spans, line_map
	end

	-- Thread items
	local items = {}
	for _, commit in ipairs(commits) do
		table.insert(items, to_thread_item(commit, width))
	end

	local thread_lines, thread_spans, thread_map = threads.render(items, width, {
		padding_x = PADDING_X,
		mode = "linked",
		content_hl = function(item, row, _)
			local out = { { start_col = 0, end_col = #row, hl_group = "AtlasTextMuted" } }
			local pipeline_state = item.meta and tostring(item.meta.pipeline_state or "") or ""

			if pipeline_state ~= "" and pipeline_state ~= "unknown" and pipeline_state ~= "loading" then
				local icon, hl = icons.get(pipeline_state, "status")
				local marker = icon .. " " .. pipeline_utils.state_label(pipeline_state)
				local start_col, end_col = row:find(marker, 1, true)
				if start_col ~= nil and end_col ~= nil then
					table.insert(out, {
						start_col = start_col - 1,
						end_col = end_col,
						hl_group = hl,
					})
				end
			end
			return out
		end,
	})

	local offset = #lines
	utils.append_block(lines, spans, { lines = thread_lines, highlights = thread_spans })
	for lnum, entry in pairs(thread_map or {}) do
		line_map[offset + lnum] = entry
	end

	return lines, spans, line_map
end

---@param _lnum integer
---@param entry table
---@return boolean
function M.is_selectable_line(_lnum, entry)
	return entry.kind == "header"
end

---@param _pr PullRequest
---@param entry table
---@return boolean|nil
function M.open_in_browser(_pr, entry)
	local url = entry.pipeline_url
	if url and url ~= "" then
		vim.ui.open(url)
		return true
	end
end

function M.show_details()
	if not detail.win then
		return
	end

	info.toggle({
		source_win = detail.win,
		content = function(line)
			local entry = detail.line_map[line]
			if entry and entry.commit then
				local commit = entry.commit
				return picker_format.commit({
					hash = commit.hash,
					message = commit.message,
					author = (commit.author_nickname ~= "" and commit.author_nickname) or commit.author_name,
					date = commit.date,
				})
			end
		end,
	})
end

---@return boolean
function M.is_loading()
	if state.commits == "loading" then
		return true
	end
	for _, status in pairs(state.status_by_hash) do
		if status == "loading" then
			return true
		end
	end
	return false
end

local function open_commit_diff()
	local pr, win = detail.current_pr, detail.win
	if not pr or not win or not vim.api.nvim_win_is_valid(win) then
		return
	end

	local entry = detail.line_map[vim.api.nvim_win_get_cursor(win)[1]]
	if entry and entry.commit then
		require("atlas.commands.open").open(entry.commit.hash, {
			repository = require("atlas.providers").resolve(pr.link.html),
		})
		return
	end

	require("atlas.pulls.diff").open_pr(pr, nil, function(err)
		if err then
			notify.error("Unable to open diff: " .. tostring(err))
		end
	end)
end

---@param buf integer
function M.activate(buf)
	local keymap = resolver.resolve("pulls.open_diff")
	if keymap == nil then
		return
	end

	help.register("Commits", {
		{
			key = keymap.key,
			desc = "Open commit diff",
			index = 2,
			opts = { nowait = true, silent = true },
			callback = open_commit_diff,
		},
	}, { index = 3, buffer = buf })
end

---@param buf integer
function M.deactivate(buf)
	close_pin()
	local keymap = resolver.resolve("pulls.open_diff")
	if keymap then
		help.remove("Commits", { { key = keymap.key } }, { buffer = buf })
	end
end

return M
