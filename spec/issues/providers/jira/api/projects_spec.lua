local fs = require("spec.support.fs_stub")

describe("issues.providers.jira.api.projects", function()
	local stub = require("luassert.stub")

	local time_stub, projects_api, client, swr
	local requests, pages

	local function project_raw(id, key)
		return { id = id, key = key, name = "Project " .. key, self = "https://jira.test/rest/api/3/project/" .. id }
	end

	local function page(values, is_last, start_at)
		return {
			values = values,
			isLast = is_last,
			startAt = start_at or 0,
			maxResults = #values,
		}
	end

	before_each(function()
		time_stub = stub(os, "time")
		time_stub.returns(1700000000)
		fs.install("/jira-projects-stub")
		package.loaded["atlas.issues.providers.jira.api.projects"] = nil
		package.loaded["atlas.providers.jira.client"] = nil
		package.loaded["atlas.core.swr"] = nil
		package.loaded["atlas.core.cache"] = nil
		package.loaded["atlas.core.memory_cache"] = nil
		client = require("atlas.providers.jira.client")
		swr = require("atlas.core.swr")
		projects_api = require("atlas.issues.providers.jira.api.projects")
		requests = 0
		pages = {}
		client.request = function(_, _, _, callback)
			requests = requests + 1
			local response = pages[requests] or page({}, true)
			callback(response, nil)
			return { cancel = function() end }
		end
	end)

	after_each(function()
		time_stub:revert()
		client.clear_cache()
		swr.clear_inflight()
		fs.uninstall()
	end)

	it("caches the project list across two calls", function()
		pages = { page({ project_raw("1", "PROJ") }, true) }

		local first, second
		projects_api.get_projects({ maxResults = 50, total = 1, status = "live" }, function(projects, err)
			first = { projects = projects, err = err }
		end)
		projects_api.get_projects({ maxResults = 50, total = 1, status = "live" }, function(projects, err)
			second = { projects = projects, err = err }
		end)

		assert.equal(1, requests)
		assert.are.equal("PROJ", first and first.projects and first.projects[1] and first.projects[1].key)
		assert.are.same(first.projects, second and second.projects)
	end)

	it("caches the full page set under one key", function()
		pages = {
			page({ project_raw("1", "ONE") }, false, 0),
			page({ project_raw("2", "TWO") }, true, 1),
		}

		local first, second
		projects_api.get_projects({ maxResults = 1, total = 2, status = "live" }, function(projects, err)
			first = { projects = projects, err = err }
		end)
		local requests_after_first = requests
		projects_api.get_projects({ maxResults = 1, total = 2, status = "live" }, function(projects, err)
			second = { projects = projects, err = err }
		end)

		assert.equal(2, requests_after_first)
		assert.equal(2, requests)
		assert.are.equal(2, first and first.projects and #first.projects)
		assert.are.same(first.projects, second and second.projects)
	end)

	it("bypasses the cache on force_refresh", function()
		pages = { page({ project_raw("1", "PROJ") }, true) }

		local calls = 0
		projects_api.get_projects({ maxResults = 50, total = 1, status = "live" }, function() end)
		projects_api.get_projects({ maxResults = 50, total = 1, status = "live", force_refresh = true }, function()
			calls = calls + 1
		end)

		assert.equal(2, requests)
		assert.equal(1, calls)
	end)

	it("serves a distinct key per query", function()
		pages = { page({ project_raw("1", "PROJ") }, true) }

		projects_api.get_projects({ maxResults = 50, total = 1, status = "live", query = "atlas" }, function() end)
		projects_api.get_projects({ maxResults = 50, total = 1, status = "live", query = "other" }, function() end)

		assert.equal(2, requests)
	end)
end)
