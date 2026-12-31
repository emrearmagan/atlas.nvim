local timers = require("spec.support.timers")

local modules = {
	"atlas.providers.forge.completion",
	"atlas.providers.forge.completion.users",
	"atlas.providers.forge.completion.references",
	"atlas.ui.shared.icons",
}

describe("Gitea and Forgejo completion", function()
	local saved, calls, responses, issue_source, pull_source
	local context = { provider = "gitea", repository = "acme/repo" }

	local function issue(number, title, state)
		return { number = number, title = title, state = state, pull_request = vim.NIL }
	end

	local function pull(number, title, state, flags)
		return { number = number, title = title, state = state, pull_request = flags or {} }
	end

	local function labels(items)
		return vim.tbl_map(function(item)
			return item.icon .. " " .. item.label:match("^%S+")
		end, items)
	end

	local function complete(source, query, ctx)
		local items, err
		source.complete(ctx or context, query, function(result, error)
			items, err = result, error
		end)
		timers.fire()
		assert.is_nil(err)
		return items
	end

	before_each(function()
		saved = {}
		for _, name in ipairs(modules) do
			saved[name] = package.loaded[name]
			package.loaded[name] = nil
		end
		timers.install()
		package.loaded["atlas.ui.shared.icons"] = {
			get = function(name)
				return name, "hl_" .. name
			end,
		}

		calls = {}
		responses = {
			["/repos/acme/repo/issues?limit=50&state=all&type=issues"] = {
				issue(1, "Open issue", "open"),
				issue(2, "Closed issue", "closed"),
			},
			["/repos/acme/repo/issues?limit=50&state=all&type=pulls"] = {
				pull(3, "Open PR", "open"),
				pull(4, "Draft PR", "open", { draft = true }),
				pull(5, "Merged PR", "closed", { merged = true }),
				pull(6, "Closed PR", "closed"),
			},
		}
		local cache = {}
		local service = {
			id = "gitea",
			name = "Gitea",
			base_url = function()
				return "https://gitea.example.com"
			end,
			url_encode = function(value)
				return value
			end,
			query = function(values)
				local keys = vim.tbl_keys(values)
				table.sort(keys)
				return "?"
					.. table.concat(
						vim.tbl_map(function(key)
							return key .. "=" .. values[key]
						end, keys),
						"&"
					)
			end,
			get_cache = function(key)
				return cache[key], cache[key] ~= nil
			end,
			set_cache = function(key, value)
				cache[key] = value
			end,
			request = function(method, endpoint, _, done)
				assert.equal("GET", method)
				calls[#calls + 1] = endpoint
				local response = responses[endpoint]
				done(response, response == nil and "404 Not Found" or nil)
			end,
		}
		local sources = require("atlas.providers.forge.completion").new(service)
		issue_source, pull_source = sources.issues, sources.pulls
	end)

	after_each(function()
		timers.restore()
		for _, name in ipairs(modules) do
			package.loaded[name] = saved[name]
		end
	end)

	it("lists recent issues and pull requests in their own sources", function()
		assert.same({ "issue #1", "success #2" }, labels(complete(issue_source, "")))
		assert.same(
			{ "pr #3", "draft_pr #4", "merged_pr #5", "declined_pr #6" },
			labels(complete(pull_source, "", { provider = "gitea", issue = { key = "acme/repo#9" } }))
		)
		complete(issue_source, "", { provider = "gitea", pr = { id = 3, repo_full_name = "acme/repo" } })
		assert.same({
			"/repos/acme/repo/issues?limit=50&state=all&type=issues",
			"/repos/acme/repo/issues?limit=50&state=all&type=pulls",
		}, calls)
	end)

	it("looks up typed numbers for the matching type only", function()
		responses["/repos/acme/repo/issues/5"] = pull(5, "Merged PR", "closed", { merged = true })
		assert.same(
			{ "#5", "#3", "#4", "#6" },
			vim.tbl_map(function(item)
				return item.insert_text
			end, complete(pull_source, "5"))
		)
		assert.same(
			{ "#1", "#2" },
			vim.tbl_map(function(item)
				return item.insert_text
			end, complete(issue_source, "5"))
		)
		assert.equal("/repos/acme/repo/issues/5", calls[2])
	end)

	it("searches titles after three characters", function()
		responses["/repos/acme/repo/issues?limit=20&q=login&state=all&type=issues"] =
			{ issue(7, "Login crash", "open") }
		complete(issue_source, "")
		complete(issue_source, "lo")
		assert.equal(1, #calls)

		assert.same(
			{ "#7", "#1", "#2" },
			vim.tbl_map(function(item)
				return item.insert_text
			end, complete(issue_source, "login"))
		)
		assert.equal("/repos/acme/repo/issues?limit=20&q=login&state=all&type=issues", calls[2])
	end)
end)
