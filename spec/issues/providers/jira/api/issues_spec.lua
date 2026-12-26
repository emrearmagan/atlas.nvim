local fs = require("spec.support.fs_stub")

describe("issues.providers.jira.api.search_issues swr", function()
	local stub = require("luassert.stub")

	local time_stub, issues_api, client, swr
	local requests, pages

	local function respond(issues, is_last)
		return { issues = issues, isLast = is_last, nextPageToken = is_last and nil or "next" }
	end

	before_each(function()
		time_stub = stub(os, "time")
		time_stub.returns(1700000000)
		fs.install("/jira-search-stub")
		package.loaded["atlas.issues.providers.jira.api.issues"] = nil
		package.loaded["atlas.providers.jira.client"] = nil
		package.loaded["atlas.core.swr"] = nil
		package.loaded["atlas.core.cache"] = nil
		package.loaded["atlas.core.memory_cache"] = nil
		client = require("atlas.providers.jira.client")
		swr = require("atlas.core.swr")
		issues_api = require("atlas.issues.providers.jira.api.issues")
		requests = 0
		pages = {}
		client.request = function(_, _, _, callback)
			requests = requests + 1
			callback(pages[requests] or respond({}, true), nil)
			return { cancel = function() end }
		end
	end)

	after_each(function()
		time_stub:revert()
		client.clear_cache()
		swr.clear_inflight()
		fs.uninstall()
	end)

	local function search(callback)
		return issues_api.search_issues("assignee = me()", callback, { pagelen = 50 })
	end

	it("fetches once, then serves the fresh copy from cache", function()
		pages = { respond({}, true) }
		local calls = {}

		search(function(page, err)
			table.insert(calls, { page = page, err = err })
		end)
		search(function(page, err)
			table.insert(calls, { page = page, err = err })
		end)

		assert.equal(1, requests)
		assert.are.same({
			{ page = { items = {}, err = nil } },
			{ page = { items = {}, err = nil } },
		}, calls)
	end)

	it("renders the stale page at once and revalidates in the background", function()
		pages = { respond({}, true) }
		local calls = {}

		search(function() end)
		time_stub.returns(1700000000 + 301)

		search(function(page, err)
			table.insert(calls, { page = page, err = err })
		end)

		assert.equal(2, requests)
		assert.are.same({
			{ page = { items = {}, err = nil } },
			{ page = { items = {}, err = nil } },
		}, calls)
	end)

	it("skips the cache on force_refresh", function()
		pages = { respond({}, true) }

		search(function() end)
		issues_api.search_issues("assignee = me()", function() end, {
			pagelen = 50,
			force_refresh = true,
		})

		assert.equal(2, requests)
	end)
end)
