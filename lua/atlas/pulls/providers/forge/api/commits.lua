local factory = {}

---@param service ForgeService
function factory.new(service)
	local json = require("atlas.core.json")
	local provider_id = service.id
	local M = {}

	---@param pr PullRequest
	---@return string|nil
	local function cache_key(pr)
		local source = pr.source
		local head = source.commit_hash
		if head == "" then
			return nil
		end
		return table.concat({
			provider_id .. ":pulls:commits",
			service.url_encode(service.base_url()),
			service.url_encode(pr.repo_full_name),
			tostring(pr.id),
			service.url_encode(head),
		}, ":")
	end

	function M.fetch(pr, opts, on_done)
		opts = opts or {}
		local key = cache_key(pr)
		if key and opts.force_refresh ~= true then
			local cached, ok = service.get_cache(key)
			if ok then
				on_done(cached, nil)
				return nil
			end
		end
		local owner, repo = service.url_encode(pr.repo.owner), service.url_encode(pr.repo.repo_name)
		local endpoint = string.format("/repos/%s/%s/pulls/%s/commits", owner, repo, pr.id)
		return service.fetch_all(endpoint, nil, {}, function(raw, err)
			if err then
				on_done(nil, err)
				return
			end
			local commits = {}
			for _, value in ipairs(raw) do
				local commit = value.commit
				local author = commit.author
				local account = json.nilify(value.author)
				local hash = value.sha
				local login = account and account.login or ""
				table.insert(commits, {
					hash = hash,
					repo_full_name = pr.repo_full_name,
					short_hash = hash:sub(1, 7),
					message = commit.message or "",
					author_name = author.name or (account and (account.full_name or account.login)) or "",
					author_nickname = login ~= "" and login or nil,
					date = author.date or value.created or "",
					html_url = value.html_url,
					statuses_url = string.format(
						"/repos/%s/%s/commits/%s/status",
						owner,
						repo,
						service.url_encode(hash)
					),
				})
			end
			if key then
				service.set_cache(key, commits)
			end
			on_done(commits, nil)
		end)
	end

	---@param pr PullRequest
	---@param method AtlasMergeMethod
	---@param on_done fun(message: { title: string, body: string }|nil, err: string|nil)
	---@return { cancel: fun() }|nil
	function M.fetch_merge_message(pr, method, on_done)
		if method == "merge" then
			on_done({ title = pr.title, body = "" }, nil)
			return nil
		end

		return M.fetch(pr, { force_refresh = true }, function(commits, err)
			if not commits then
				on_done(nil, err)
				return
			end
			if #commits == 1 then
				local message = vim.trim(commits[1].message):gsub("\r\n", "\n")
				local title, body = message:match("^([^\n]*)\n*(.*)$")
				on_done({ title = title, body = body }, nil)
				return
			end

			local messages = {}
			for i = #commits, 1, -1 do
				local text = vim.trim(commits[i].message):gsub("\r\n", "\n")
				messages[#messages + 1] = "* " .. text:gsub("\n([^\n])", "\n  %1")
			end
			on_done({ title = pr.title, body = table.concat(messages, "\n") }, nil)
		end)
	end

	return M
end

return factory
