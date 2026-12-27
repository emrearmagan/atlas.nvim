local config = require("atlas.config")
local git = require("atlas.core.git")
local notes = require("atlas.pulls.notes")
local notify = require("atlas.core.notify")
local providers = require("atlas.providers")
local request_scope = require("atlas.core.requests")
local review = require("atlas.pulls.actions.review")

local M = {}

local requests = request_scope.new()

---@param repository AtlasTarget
---@param branch string
---@param on_done fun(pr: PullRequest|nil, data: PullsReviewData|nil)
local function fetch_comments(repository, branch, on_done)
	local provider = config.provider_options(repository.provider) and providers.load(repository.provider, "pulls")
	if not provider then
		on_done(nil, nil)
		return
	end

	---@cast provider PullsProvider
	requests.run(function(done)
		local view = provider.search_view({ repository = repository.repo_full_name, branch = branch })
		return provider.capabilities.core.fetch_pullrequests(view, { force_refresh = true, pagelen = 50 }, done)
	end, function(page, errors)
		if errors and #errors > 0 then
			notify.warn(table.concat(errors, "; "), { vim_notify = true })
		end

		local pr = vim.tbl_filter(function(item)
			return item.state == "open" or item.state == "draft"
		end, page and page.items or {})[1]
		if not pr then
			on_done(nil, nil)
			return
		end

		requests.run(function(done)
			return provider.capabilities.reviews.fetch_threads(pr, { force_refresh = true }, done)
		end, function(data, err)
			if err then
				notify.warn(err, { vim_notify = true })
			end
			on_done(pr, data)
		end)
	end)
end

---@param root string
---@param branch string
---@param open_notes AtlasNote[]
---@param data PullsReviewData|nil
local function show(root, branch, open_notes, data)
	requests.run(function(done)
		return notes.locate(root, nil, open_notes, done)
	end, function(positions)
		---@type { filename: string, lnum: integer, lines: string[] }[]
		local entries = {}
		for _, note in ipairs(open_notes) do
			local lines = vim.split(vim.trim(note.body), "\r?\n")
			lines[1] = string.format("[%s] %s", note.type:upper(), lines[1])
			table.insert(entries, {
				filename = vim.fs.joinpath(root, note.file_path),
				lnum = positions[note.id].start_line or 1,
				lines = lines,
			})
		end

		for _, thread in ipairs(data and review.group_comments(data.comments, data.tasks) or {}) do
			local comment = thread.comment
			local inline = comment.inline
			local position = inline or comment.file
			if position and comment.state ~= "RESOLVED" and not comment.deleted then
				local lines = vim.split(vim.trim(comment.body), "\r?\n")
				lines[1] = string.format("@%s: %s", comment.author and comment.author.username or "unknown", lines[1])
				table.insert(entries, {
					filename = vim.fs.joinpath(root, position.path),
					lnum = inline and (inline.to or inline.from) or 1,
					lines = lines,
				})
			end
		end

		if #entries == 0 then
			notify.info("No open comments or notes on " .. branch)
			return
		end

		table.sort(entries, function(left, right)
			if left.filename ~= right.filename then
				return left.filename < right.filename
			end
			return left.lnum < right.lnum
		end)

		local items = {}
		for _, entry in ipairs(entries) do
			table.insert(items, { filename = entry.filename, lnum = entry.lnum, text = entry.lines[1] })
			for index = 2, #entry.lines do
				table.insert(items, { text = entry.lines[index] })
			end
		end
		notify.clear()
		vim.fn.setqflist({}, " ", { title = "Atlas " .. branch, items = items })
		vim.cmd.copen()
	end)
end

function M.run()
	requests.cancel()
	requests = request_scope.new()

	requests.run(function(done)
		return git.repo_root(nil, done)
	end, function(root, root_error)
		if not root then
			notify.warn(root_error, { vim_notify = true })
			return
		end

		requests.all({
			repository = function(done)
				return git.local_repository(root, done)
			end,
			branch = function(done)
				return git.current_branch(root, done)
			end,
		}, function(values, errors)
			local repository, branch = values.repository, values.branch
			if not repository or not branch then
				notify.warn(errors.branch or errors.repository or "No supported Git repository found", {
					vim_notify = true,
				})
				return
			end

			notify.loading("Loading comments and notes for " .. branch .. "...")
			fetch_comments(repository, branch, function(pr, data)
				-- Your own notes on the branch, and the ones you left reviewing its pull request.
				local open_notes = {}
				local found = {
					branch = notes.for_branch(repository, branch),
					pr = pr and notes.for_pull_request(pr) or nil,
				}
				for _, document in pairs(found) do
					for _, note in ipairs(document.items) do
						if not note.resolved then
							table.insert(open_notes, note)
						end
					end
				end

				show(root, branch, open_notes, data)
			end)
		end)
	end)
end

return M
