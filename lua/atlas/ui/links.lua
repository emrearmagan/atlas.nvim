local M = {}

local config = require("atlas.config")
local icons = require("atlas.ui.shared.icons")
local image = require("atlas.ui.image")
local markdown_highlights = require("atlas.formats.markdown.highlights")
local notify = require("atlas.core.notify")
local open = require("atlas.commands.open")
local picker_format = require("atlas.ui.picker.format")
local providers = require("atlas.providers")
local request_scope = require("atlas.core.requests")
local view = require("atlas.ui.popups.view")

local fetch_requests = request_scope.new()
local preview_requests = request_scope.new()

---@type table<AtlasRelationship, string>
local relationship_highlights = {
	closes = "AtlasTextPositive",
	["closed by"] = "AtlasTextPositive",
	blocks = "AtlasTextWarning",
	["blocked by"] = "AtlasTextWarning",
	["is blocked by"] = "AtlasTextWarning",
	parent = "AtlasLogInfo",
	["sub-issue"] = "AtlasLogInfo",
	child = "AtlasLogInfo",
}

---@param link AtlasLink
---@param err string|nil
---@return AtlasPickerPreview
local function link_preview(link, err)
	local title = (link.title or link.key or link.url):gsub("%c", " ")
	local lines = { "# " .. title, "", "**URL:** " .. link.url }

	if err then
		vim.list_extend(lines, { "", "> Could not load: " .. err:gsub("%c", " ") })
	end
	return { title = link.key or title, lines = lines }
end

-- Loads the details too, the list data alone has no description or labels.
---@param target AtlasTarget
---@param item PullRequest|Issue
---@param width integer
---@param done fun(preview: AtlasPickerPreview)
---@return { cancel: fun() }|nil
local function item_preview(target, item, width, done)
	local provider = providers.load(target.provider, target.domain)
	if target.entity == "pr" then
		---@cast provider PullsProvider
		---@cast item PullRequest
		return provider.capabilities.core.fetch_pullrequest(item, { force_refresh = false }, function(details)
			done(picker_format.pullrequest(item, details, width))
		end)
	end

	---@cast provider IssuesProvider
	---@cast item Issue
	return provider.capabilities.core.fetch_issue(item, nil, function(details)
		done(picker_format.issue(item, details, width, {
			provider = target.provider,
			fields = { { "Repository", target.repo_full_name } },
		}))
	end)
end

---@param link AtlasLink
---@param done fun(preview: AtlasPickerPreview)
---@param width integer
---@return { cancel: fun() }|nil
local function preview(link, done, width)
	local target = providers.resolve(link.url)
	local provider = target
		and config.provider_options(target.provider) ~= nil
		and providers.load(target.provider, target.domain)
	if not target or not provider then
		done(picker_format.markdown(link_preview(link), width))
		return nil
	end

	local scope = request_scope.new()
	local function show(item, err)
		if not item then
			done(picker_format.markdown(link_preview(link, err), width))
			return
		end
		scope.run(function(loaded)
			return item_preview(target, item, width, loaded)
		end, done)
	end

	if target.entity == "pr" and target.id and target.repo_full_name then
		---@cast provider PullsProvider
		local core = provider.capabilities.core
		---@type PullRequestRef
		local ref = { id = target.id, repo_full_name = target.repo_full_name }

		scope.run(function(fetched)
			return core.fetch_by_refs({ ref }, { force_refresh = false }, fetched)
		end, function(pulls, err)
			show(pulls and pulls[1], err or "Pull request not found")
		end)
		return { cancel = scope.cancel }
	end

	---@cast provider IssuesProvider
	local ref = target.entity == "issue" and provider.issue_ref(target) or nil
	if not ref then
		done(picker_format.markdown(link_preview(link), width))
		return nil
	end

	local core = provider.capabilities.core
	scope.run(function(fetched)
		return core.fetch_by_refs({ ref }, { force_refresh = false }, fetched)
	end, function(issues, err)
		show(issues and issues[1], err or "Issue not found")
	end)
	return { cancel = scope.cancel }
end

---@param target AtlasTarget
---@param done fun(preview: AtlasPickerPreview|nil, err: string|nil)
---@return { cancel: fun() }
local function commit_preview(target, done)
	local repo_full_name = target.repo_full_name
	---@cast repo_full_name string
	local commit = tostring(target.id)
	local scope = request_scope.new()

	scope.run(function(prepared)
		return require("atlas.core.git.checkout").prepare_commit(repo_full_name, target.url, commit, nil, prepared)
	end, function(root, err)
		if not root then
			done(nil, err or ("No local clone of " .. repo_full_name))
			return
		end
		scope.run(function(loaded)
			return require("atlas.core.git").branch_commits(root, commit .. "^!", loaded)
		end, function(commits, load_err)
			done(commits and commits[1] and picker_format.commit(commits[1]), load_err)
		end)
	end)
	return { cancel = scope.cancel }
end

---@param win integer
---@return { url?: string, image?: boolean, reference?: string }|nil
local function link_at_cursor(win)
	local buf = vim.api.nvim_win_get_buf(win)
	local row, col = unpack(vim.api.nvim_win_get_cursor(win))
	-- We pad most of our UI with a space, so on that padding use the first character after it.
	local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ""
	col = math.max(col, #line:match("^%s*"))

	local marks = vim.api.nvim_buf_get_extmarks(
		buf,
		-1,
		{ row - 1, col },
		{ row - 1, col },
		{ details = true, type = "highlight", overlap = true }
	)
	for _, mark in ipairs(marks) do
		local details = mark[4] or {}
		if details.url then
			return { url = details.url, image = details.hl_group == markdown_highlights.groups.image }
		elseif details.hl_group == markdown_highlights.groups.reference then
			local text = vim.api.nvim_buf_get_text(buf, mark[2], mark[3], mark[2], details.end_col or mark[3], {})
			return { reference = text[1] }
		end
	end
end

---@param load fun(done: fun(preview: AtlasPickerPreview|nil, err: string|nil)): { cancel: fun() }|nil
local function show_preview(load)
	preview_requests.cancel()
	preview_requests = request_scope.new()
	notify.loading("Loading preview...")
	preview_requests.run(load, function(content, err)
		notify.clear()
		if not content then
			notify.error(err or "Nothing to preview")
			return
		end

		view.open({
			title = { { content.title or "" } },
			text = table.concat(content.lines, "\n"),
			highlights = content.highlights,
			filetype = content.filetype,
		})
	end)
end

---Opens the link under the cursor in Atlas, or warns when there is nothing to open.
---@param win integer
---@param opts { back?: fun(), repository_url?: string } References like #12 resolve against the repository of `repository_url`.
function M.open_at_cursor(win, opts)
	local link = link_at_cursor(win)
	local repository = opts.repository_url and providers.resolve(opts.repository_url)
	if link and link.url then
		M.open(link.url, opts.back)
	elseif link and link.reference and repository then
		open.open(link.reference, { back = opts.back, repository = repository })
	else
		notify.warn("Nothing to open under the cursor")
	end
end

---@param win integer
---@param opts { repository_url?: string } References like #12 resolve against the repository of `repository_url`.
---@return boolean opened False when there is no link under the cursor.
function M.browse_at_cursor(win, opts)
	local link = link_at_cursor(win)
	if not link then
		return false
	end

	if link.url then
		vim.ui.open(link.url)
		return true
	end

	local repository = opts.repository_url and providers.resolve(opts.repository_url)
	if not repository then
		return false
	end

	local resolved = providers.reference(link.reference, repository)
	if resolved and resolved.entity == "commit" then
		vim.ui.open(resolved.url)
		return true
	end

	notify.loading("Loading " .. link.reference .. "...")
	open.find_reference(link.reference, repository, function(target, item, err)
		notify.clear()
		local url = target and item and (target.entity == "pr" and item.link.html or item.url)
		if url then
			vim.ui.open(url)
		else
			notify.error(err or ("No URL for " .. link.reference), { vim_notify = true })
		end
	end)
	return true
end

---@param win integer
---@param opts { provider: AtlasProviderId, ref?: string, repository_url?: string } References like #12 resolve against the repository of `repository_url`.
---@return boolean previewed False when there is nothing to preview under the cursor.
function M.preview_at_cursor(win, opts)
	local link = link_at_cursor(win)
	if not link then
		return false
	end

	local width = math.min(100, vim.o.columns - 4)
	if link.reference then
		local repository = opts.repository_url and providers.resolve(opts.repository_url)
		if not repository or not config.provider_options(repository.provider) then
			return false
		end
		local resolved = providers.reference(link.reference, repository)
		if resolved and resolved.entity == "commit" then
			show_preview(function(done)
				return commit_preview(resolved, done)
			end)
			return true
		end
		show_preview(function(done)
			return open.find_reference(link.reference, repository, function(target, item, err)
				if not target or not item then
					done(nil, err)
					return
				end
				preview_requests.run(function(loaded)
					return item_preview(target, item, width, loaded)
				end, done)
			end)
		end)
		return true
	end

	local url = link.url
	if not url then
		return false
	end
	if link.image then
		image.open(url, opts)
		return true
	end

	local target = providers.resolve(url)
	if not target or not config.provider_options(target.provider) then
		return false
	end
	if target.entity == "commit" then
		show_preview(function(done)
			return commit_preview(target, done)
		end)
		return true
	end
	if target.entity ~= "pr" and target.entity ~= "issue" then
		return false
	end
	show_preview(function(done)
		return preview({ url = url }, done, width)
	end)
	return true
end

---@param url string
---@param back fun()|nil
function M.open(url, back)
	local target = providers.resolve(url)
	if target and config.provider_options(target.provider) then
		open.open(url, { back = back })
	else
		notify.warn("Can't open this in Atlas")
	end
end

---@param links AtlasLink[]
---@param back fun()|nil
local function pick(links, back)
	if #links == 0 then
		notify.info("No links found")
		return
	end

	local previews = {}

	require("atlas.ui.picker").select_with_preview({
		title = "Links",
		items = links,
		key = function(link)
			return link.url
		end,
		format_item = function(link)
			local title = link.title ~= "" and link.title or link.key or link.url
			local text = icons.get("link") .. " " .. title:gsub("%c", " ")
			local relationship = link.relationship or ""
			if relationship == "" then
				return text
			end

			local highlight = relationship_highlights[vim.trim(relationship):lower()] or "AtlasTextMuted"
			return relationship .. " " .. text, { { relationship, highlight }, { " " .. text } }
		end,
		preview_item = function(link, done, width)
			if previews[link.url] then
				done(previews[link.url])
				return nil
			end

			return preview(link, function(result)
				previews[link.url] = result
				done(result)
			end, width)
		end,
		on_select = function(link)
			local target = link and providers.resolve(link.url)
			if target and config.provider_options(target.provider) then
				open.open(link.url, { back = back })
			elseif link then
				vim.ui.open(link.url)
			end
		end,
	})
end

---@param provider PullsProvider|IssuesProvider
---@param entity PullRequest|Issue
---@param kind "pr"|"issue"
---@param opts { force_refresh: boolean|nil }|nil
---@param on_done fun(links: AtlasLink[]|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch(provider, entity, kind, opts, on_done)
	local fetch_links = provider.shared.fetch_links
	if not fetch_links then
		on_done({}, nil)
		return nil
	end

	return fetch_links(kind, entity, opts, on_done)
end

---@param provider PullsProvider|IssuesProvider
---@param entity PullRequest|Issue
---@param kind "pr"|"issue"
---@param items AtlasLink[]|nil Items already loaded, or nil to fetch them.
---@param back fun()|nil Reopens the panel the link was opened from, when going back.
function M.select(provider, entity, kind, items, back)
	if items then
		pick(items, back)
		return
	end

	fetch_requests.cancel()
	fetch_requests = request_scope.new()
	notify.loading("Loading links...")

	fetch_requests.run(function(done)
		return M.fetch(provider, entity, kind, nil, done)
	end, function(fetched, err)
		notify.clear()
		if err then
			notify.error("Links unavailable: " .. err)
			return
		end

		pick(fetched or {}, back)
	end)
end

return M
