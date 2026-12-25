local timers = require("spec.support.timers")

local modules = {
	"atlas.providers.github.client",
	"atlas.providers.github.users",
	"atlas.providers.github.completion",
	"atlas.providers.github.completion.users",
	"atlas.providers.github.completion.issues",
	"atlas.providers.github.completion.pulls",
	"atlas.providers.github.completion.references",
	"atlas.ui.shared.icons",
}

describe("GitHub completion", function()
	local saved, source, calls, failure, repository_users, participants, reviewers
	local issue_source, pull_source, reference_response, request_handle, lookup_response

	before_each(function()
		saved = {}
		for _, name in ipairs(modules) do
			saved[name] = package.loaded[name]
			package.loaded[name] = nil
		end
		calls, failure = {}, nil
		repository_users = { { id = "U1", login = "alice", name = "Alice" } }
		participants = {}
		reviewers = {}
		reference_response = { issues = { { number = 42, title = "Fix login", state = "OPEN" } }, pulls = {} }
		request_handle = { cancel = function() end }
		lookup_response = nil
		timers.install()
		package.loaded["atlas.ui.shared.icons"] = {
			get = function(name)
				return name, "hl_" .. name
			end,
		}
		local cache = {}
		package.loaded["atlas.providers.github.client"] = {
			get_cache = function(key)
				return cache[key], cache[key] ~= nil
			end,
			set_cache = function(key, value)
				cache[key] = value
			end,
			gh = function(args, done)
				calls[#calls + 1] = args
				local command = table.concat(args, " ")
				if command:find("    issueOrPullRequest(number: $number) {", 1, true) then
					if not lookup_response then
						done(nil, "Could not resolve to an issue or pull request")
						return request_handle
					end
					local node = command:find("... on Issue", 1, true) and lookup_response.issue or lookup_response.pull
					done({ data = { repository = { issueOrPullRequest = node or {} } } }, failure)
					return request_handle
				end
				if command:find("search=repo:", 1, true) then
					local kind = command:find(" is:pr ", 1, true) and "pulls" or "issues"
					done({ data = { search = { nodes = reference_response[kind] } } }, failure)
					return
				end
				done({
					data = {
						repository = {
							mentionableUsers = { nodes = repository_users },
							item = command:find("fetchParticipants=true", 1, true) and {
								participants = { nodes = vim.deepcopy(participants) },
								reviewRequests = { nodes = reviewers },
							} or nil,
						},
					},
				}, failure)
			end,
		}
		source = require("atlas.providers.github.completion").users
		issue_source = require("atlas.providers.github.completion").issues
		pull_source = require("atlas.providers.github.completion").pulls
	end)

	after_each(function()
		timers.restore()
		for _, name in ipairs(modules) do
			package.loaded[name] = saved[name]
		end
	end)

	it("fetches mentionable users for creation and canonical issue or PR refs", function()
		local items
		local queries = { "ali", "alic", "alice" }
		for index, context in ipairs({
			{ provider = "github", repository = "acme/create" },
			{ provider = "github", issue = { key = "acme/issues#42" } },
			{ provider = "github", pr = { id = 42, repo_full_name = "acme/pulls" } },
		}) do
			source.complete(context, queries[index], function(result, err)
				assert.is_nil(err)
				items = result
			end)
			timers.fire()
		end
		assert.same(
			{ { label = "@alice", insert_text = "@alice", filter_text = "alice Alice", detail = "Alice" } },
			items
		)
		assert.equal(3, #calls)
		for index, repo in ipairs({ "create", "issues", "pulls" }) do
			local args = table.concat(calls[index], " ")
			assert.truthy(args:find("owner=acme", 1, true))
			assert.truthy(args:find("repo=" .. repo, 1, true))
			assert.truthy(args:find("search=" .. queries[index], 1, true))
		end
	end)

	it("ranks participants before reviewers and repository users without duplicates", function()
		local pr_context = { provider = "github", pr = { id = 42, repo_full_name = "acme/repo" } }
		local carol = { id = "U2", login = "carol", name = "Carol" }
		local donna = { id = "U3", login = "donna", name = "Donna" }
		local david = { id = "U4", login = "david", name = "David" }
		local dan = { id = "U5", login = "dan", name = "Dan" }
		local items
		repository_users = { dan, david, carol }
		participants = { carol, donna }
		reviewers = { { requestedReviewer = donna }, { requestedReviewer = david }, { requestedReviewer = {} } }
		source.complete(pr_context, "", function(result, err)
			assert.is_nil(err)
			items = result
		end)
		assert.same(
			{ "@carol", "@donna", "@david", "@dan" },
			vim.tbl_map(function(item)
				return item.insert_text
			end, items)
		)
	end)

	it("includes issue participants when the repository is already supplied", function()
		local context = { provider = "github", repository = "acme/repo", issue = { key = "acme/repo#42" } }
		participants = { { id = "U2", login = "bob", name = "Bob" } }
		source.complete(context, "", function(items, err)
			assert.is_nil(err)
			assert.equal("@bob", items[1].insert_text)
			assert.equal("@alice", items[2].insert_text)
		end)
		local command = table.concat(calls[1], " ")
		assert.truthy(command:find("number=42", 1, true))
		assert.truthy(command:find("fetchParticipants=true", 1, true))
	end)

	it("caches results including empty lists per repository, item, and query", function()
		local creation = { provider = "github", repository = "acme/repo" }
		local pr = { provider = "github", pr = { id = 42, repo_full_name = "acme/repo" } }
		local cases = {
			{ creation, "" },
			{ pr, "" },
			{ { provider = "github", pr = { id = 43, repo_full_name = "acme/repo" } }, "" },
			{ { provider = "github", pr = { id = 42, repo_full_name = "acme/other" } }, "" },
		}
		repository_users = {}
		participants = { { id = "U2", login = "bob", name = "Bob" } }
		local results = {}
		for index, case in ipairs(cases) do
			source.complete(case[1], case[2], function(items, err)
				assert.is_nil(err)
				results[index] = items
			end)
		end
		assert.equal(#cases, #calls)
		assert.same({}, results[1])
		assert.equal("@bob", results[2][1].insert_text)

		participants = {}
		for index, case in ipairs(cases) do
			local cached
			source.complete(case[1], case[2], function(items, err)
				assert.is_nil(err)
				cached = items
			end)
			assert.same(results[index], cached)
		end
		assert.equal(#cases, #calls)
	end)

	describe("user search", function()
		local context = { provider = "github", repository = "acme/repo" }

		local function complete(query, request)
			local items, err
			source.complete(context, query, function(result, error)
				items, err = result, error
			end, request)
			return function()
				assert.is_nil(err)
				return items
			end
		end

		local function full_page()
			local users = {}
			for index = 1, 50 do
				users[index] = { id = "U" .. index, login = "dev" .. index, name = "Dev " .. index }
			end
			return users
		end

		it("reuses a list below the limit for longer queries without a request", function()
			complete("")
			local items = complete("ali")()
			assert.equal(1, #calls)
			assert.equal(0, #timers.pending())
			assert.equal("@alice", items[1].insert_text)
		end)

		it("searches again after a delay while the list fills the limit", function()
			repository_users = full_page()
			complete("")
			local result = complete("d")
			assert.equal(1, #calls)
			assert.equal(200, timers.pending()[1].ms)
			timers.fire()
			assert.equal(2, #calls)
			assert.truthy(table.concat(calls[2], " "):find("search=d", 1, true))
			assert.equal(50, #result())

			repository_users = { { id = "U51", login = "disrupted", name = "Disrupted" } }
			complete("dis")
			timers.fire()
			assert.equal(3, #calls)
			assert.equal("@disrupted", complete("disr")()[1].insert_text)
			assert.equal(3, #calls)
		end)

		it("shows the closest shorter list when the buffer changed during the delay", function()
			repository_users = full_page()
			complete("")
			local result = complete("d", {
				stale = function()
					return true
				end,
			})
			timers.fire()
			assert.equal(1, #calls)
			assert.equal(50, #result())

			complete("d")
			timers.fire()
			assert.equal(2, #calls)
		end)
	end)

	local fire = timers.fire

	local function texts(items)
		return vim.tbl_map(function(item)
			return item.insert_text
		end, items)
	end

	it("fetches recent issues using repository, PR, and issue contexts", function()
		for _, context in ipairs({
			{ provider = "github", repository = "acme/create" },
			{ provider = "github", pr = { id = 42, repo_full_name = "acme/pulls" } },
			{ provider = "github", issue = { key = "acme/issues#42" } },
		}) do
			issue_source.complete(context, "", function(items, err)
				assert.is_nil(err)
				assert.same({
					{
						label = "#42 Fix login",
						icon = "issue",
						icon_hl = "hl_issue",
						insert_text = "#42",
						filter_text = "42 Fix login",
					},
				}, items)
			end)
		end
		for index, repo in ipairs({ "create", "pulls", "issues" }) do
			local command = table.concat(calls[index], " ")
			assert.truthy(command:find("search=repo:acme/" .. repo .. " is:issue sort:updated-desc", 1, true))
			assert.truthy(command:find("first=100", 1, true))
		end
	end)

	it("maps pull request states and keeps repositories and kinds separate", function()
		local context = { provider = "github", repository = "acme/repo" }
		reference_response = {
			issues = {
				{ number = 77, title = "Linear issue", state = "OPEN" },
				{ number = 178, title = "Closed issue", state = "CLOSED" },
			},
			pulls = {
				{ number = 78, title = "Linear pull request", state = "OPEN", isDraft = false },
				{ number = 179, title = "Closed pull request", state = "CLOSED", isDraft = true },
				{ number = 180, title = "Merged pull request", state = "MERGED", isDraft = true },
				{ number = 181, title = "Draft pull request", state = "OPEN", isDraft = true },
			},
		}
		for _, case in ipairs({
			{ issue_source, { "issue #77", "success #178" } },
			{ pull_source, { "pr #78", "declined_pr #179", "merged_pr #180", "draft_pr #181" } },
		}) do
			for _ = 1, 2 do
				case[1].complete(context, "", function(items, err)
					assert.is_nil(err)
					assert.same(
						case[2],
						vim.tbl_map(function(item)
							return item.icon .. " " .. item.label:match("^%S+")
						end, items)
					)
				end)
			end
		end
		assert.equal(2, #calls)
		local command = table.concat(calls[2], " ")
		assert.truthy(command:find("search=repo:acme/repo is:pr sort:updated-desc", 1, true))
		assert.truthy(command:find("isDraft", 1, true))

		issue_source.complete({ provider = "github", issue = { key = "acme/repo#8" } }, "", function(items)
			assert.equal("#77", items[1].insert_text)
		end)
		assert.equal(2, #calls)
		issue_source.complete({ provider = "github", repository = "acme/other" }, "", function() end)
		assert.equal(3, #calls)
	end)

	it("waits for three characters before searching titles", function()
		issue_source.complete({ provider = "github", repository = "acme/repo" }, "lo", function(items)
			assert.same({ "#42" }, texts(items))
		end)
		assert.equal(0, #timers.pending())
		assert.equal(1, #calls)
	end)

	it("searches titles after a delay and merges results before recent references", function()
		local context = { provider = "github", repository = "acme/repo" }
		local items
		issue_source.complete(context, "", function() end)
		reference_response.issues = {
			{ number = 7, title = "Login crash", state = "OPEN" },
			{ number = 42, title = "Fix login", state = "OPEN" },
		}
		issue_source.complete(context, "Login", function(result, err)
			assert.is_nil(err)
			items = result
		end)
		assert.is_nil(items)
		assert.equal(1, #calls)
		assert.equal(200, timers.pending()[1].ms)

		fire()
		assert.same({ "#7", "#42" }, texts(items))
		local command = table.concat(calls[2], " ")
		assert.truthy(command:find('search=repo:acme/repo is:issue in:title "Login"', 1, true))
		assert.truthy(command:find("first=20", 1, true))

		items = nil
		issue_source.complete(context, "login", function(result)
			items = result
		end)
		assert.same({ "#7", "#42" }, texts(items))
		assert.equal(0, #timers.pending())
		assert.equal(2, #calls)
	end)

	it("skips the search when the buffer changed during the delay", function()
		local context = { provider = "github", repository = "acme/repo" }
		local stale = true
		local request = {
			stale = function()
				return stale
			end,
		}
		issue_source.complete(context, "", function() end)
		local items
		for _ = 1, 2 do
			issue_source.complete(context, "crash", function(result, err)
				assert.is_nil(err)
				items = result
			end, request)
			fire()
			assert.same({ "#42" }, texts(items))
			assert.equal(1, #calls)
		end
		stale = false
		issue_source.complete(context, "crash", function() end, request)
		fire()
		assert.equal(2, #calls)
	end)

	it("cancels a pending search before it starts", function()
		local context = { provider = "github", repository = "acme/repo" }
		issue_source.complete(context, "", function() end)
		local called = false
		local handle = issue_source.complete(context, "crash", function()
			called = true
		end)
		handle.cancel()
		fire()
		assert.is_false(called)
		assert.equal(1, #calls)
		assert.equal(0, #timers.pending())
	end)

	it("looks up typed numbers directly and falls back to recent references when missing", function()
		local context = { provider = "github", repository = "acme/repo" }
		lookup_response = { issue = { number = 1234, title = "Old issue", state = "CLOSED" } }
		local items
		for _, reference_source in ipairs({ issue_source, pull_source }) do
			reference_source.complete(context, "1234", function(result, err)
				assert.is_nil(err)
				items = result
			end)
			fire()
		end
		assert.same({}, items)
		issue_source.complete(context, "1234", function(result)
			items = result
		end)
		assert.same({ "#1234", "#42" }, texts(items))

		local command = table.concat(calls[2], " ")
		assert.truthy(command:find("issueOrPullRequest", 1, true))
		assert.truthy(command:find("owner=acme", 1, true))
		assert.truthy(command:find("name=repo", 1, true))
		assert.truthy(command:find("number=1234", 1, true))

		lookup_response = nil
		local before = #calls
		for _ = 1, 2 do
			issue_source.complete(context, "999", function(result, err)
				assert.is_nil(err)
				items = result
			end)
			fire()
		end
		assert.same({ "#42" }, texts(items))
		assert.equal(before + 2, #calls)
	end)

	it("caches empty reference lists and retries failures", function()
		reference_response.issues = {}
		for _ = 1, 2 do
			issue_source.complete({ provider = "github", repository = "acme/empty" }, "", function(items, err)
				assert.is_nil(err)
				assert.same({}, items)
			end)
		end
		assert.equal(1, #calls)

		failure = "Request failed"
		for _ = 1, 2 do
			issue_source.complete({ provider = "github", repository = "acme/repo" }, "Linear", function(items, err)
				assert.is_nil(items)
				assert.equal(failure, err)
			end)
			fire()
		end
		assert.equal(5, #calls)
	end)
end)
