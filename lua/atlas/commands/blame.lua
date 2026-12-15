local config = require("atlas.config")
local diff = require("atlas.pulls.diff")
local git = require("atlas.core.git")
local notify = require("atlas.core.notify")
local providers = require("atlas.providers")
local request_scope = require("atlas.core.requests")

local M = {}

local requests = request_scope.new()

function M.run()
	requests.cancel()
	requests = request_scope.new()

	local path = vim.api.nvim_buf_get_name(0)
	if path == "" or vim.bo.buftype ~= "" then
		notify.warn("Open a file to blame", { vim_notify = true })
		return
	end

	local cwd = vim.fs.dirname(path)
	local line = vim.api.nvim_win_get_cursor(0)[1]
	-- Blame the buffer instead of the file on disk, so unsaved edits don't shift the line.
	local contents = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n") .. "\n"

	requests.all({
		blame = function(done)
			local args = { "blame", "--porcelain", "-L", line .. "," .. line, "--contents", "-", "--", path }
			return git.run(args, { cwd = cwd, text = true, stdin = contents }, function(result)
				if result.code ~= 0 then
					local stderr = vim.trim(result.stderr or "")
					done(nil, stderr ~= "" and stderr or "Unable to blame this line")
					return
				end
				done(result.stdout)
			end)
		end,
		repository = function(done)
			return git.local_repository(cwd, done)
		end,
	}, function(values, errors)
		if not values.blame then
			notify.error(errors.blame, { vim_notify = true })
			return
		end

		-- values.blame looks like:
		-- 1a2b3c4d5e6f 3 5 1    <- commit, line in that commit, line now, count
		-- author alice
		-- ...
		-- filename lua/atlas/commands/search/init.lua
		local sha = values.blame:match("^%x+")
		if sha:match("^0+$") then
			notify.info("Not committed yet", { vim_notify = true })
			return
		end
		local file = values.blame:match("\nfilename ([^\n]+)")
		local commit_line = tonumber(values.blame:match("^%x+ (%d+)"))

		local repository = values.repository
		if not repository or not config.provider_options(repository.provider) then
			diff.open_commit({ commit = sha, root = cwd, path = file, line = commit_line })
			return
		end

		local provider = providers.load(repository.provider, "pulls")
		---@cast provider PullsProvider
		local fetch_commit_pull = provider.capabilities.core.fetch_commit_pull
		if not fetch_commit_pull then
			diff.open_commit({ commit = sha, root = cwd, path = file, line = commit_line })
			return
		end

		notify.loading("Finding pull request...")
		requests.run(function(done)
			return fetch_commit_pull(repository.repo_full_name, sha, done)
		end, function(id, err)
			notify.clear()
			if err then
				notify.warn("Could not find the pull request: " .. err, { vim_notify = true })
			end

			if not id then
				diff.open_commit({ commit = sha, root = cwd, path = file, line = commit_line })
				return
			end

			diff.open_pr(
				{ provider = repository.provider, repo_full_name = repository.repo_full_name, id = id },
				{ root = cwd, path = file, line = commit_line }
			)
		end)
	end)
end

return M
