local fs = require("spec.support.fs_stub")

describe("targeted write invalidation", function()
	local stub = require("luassert.stub")

	local time_stub, client, swr, http_response, saved_providers
	local config = require("atlas.config")

	before_each(function()
		time_stub = stub(os, "time")
		time_stub.returns(1700000000)
		fs.install("/invalidation-stub")
		package.loaded["atlas.providers.jira.client"] = nil
		package.loaded["atlas.core.swr"] = nil
		package.loaded["atlas.core.cache"] = nil
		package.loaded["atlas.core.memory_cache"] = nil
		package.loaded["atlas.core.http"] = nil
		package.preload["atlas.core.http"] = function()
			return {
				curl_request = function(_, _, _, _, callback)
					callback(http_response, nil)
					return { job_id = 1, cancel = function() end }
				end,
				curl_text_request = function(_, _, _, _, callback)
					callback(http_response, nil, 200)
					return { job_id = 1, cancel = function() end }
				end,
				download = function(_, _, callback)
					callback(nil, "not used")
					return { job_id = 1, cancel = function() end }
				end,
				redirect_location = function(_, _, callback)
					callback(nil, "not used")
					return { job_id = 1, cancel = function() end }
				end,
			}
		end
		client = require("atlas.providers.jira.client")
		saved_providers = config.options.providers
		config.options.providers = {
			jira = { base_url = "https://jira.test", email = "a@b.c", token = "t" },
		}
		swr = require("atlas.core.swr")
		http_response = {}
	end)

	after_each(function()
		time_stub:revert()
		config.options.providers = saved_providers
		package.preload["atlas.core.http"] = nil
		client.clear_cache()
		swr.clear_inflight()
		fs.uninstall()
	end)

	it("a comment write clears the issue keys but keeps the project list", function()
		client.set_cache("issue-details:PROJ-1", { title = "Issue" })
		client.set_cache("panel:comments:v2:PROJ-1", { comments = {} })
		client.set_cache("projects:list", { items = { "PROJ" } })

		local result
		client.request("POST", "/issue/PROJ-1/comment", { body = "hi" }, function(value, err)
			result = { value = value, err = err }
		end)

		assert.is_nil(result and result.err)
		assert.is_nil(client.get_cache("issue-details:PROJ-1"))
		assert.is_nil(client.get_cache("panel:comments:v2:PROJ-1"))
		assert.are.same({ items = { "PROJ" } }, client.get_cache("projects:list"))
	end)

	it("a worklog write on another issue keeps this issue's keys", function()
		client.set_cache("issue-details:PROJ-1", { title = "Issue" })

		local result
		client.request("POST", "/issue/PROJ-2/worklog", { time = "1h" }, function(value, err)
			result = { value = value, err = err }
		end)

		assert.is_nil(result and result.err)
		assert.is_nil(client.get_cache("issue-details:PROJ-2"))
		assert.are.same({ title = "Issue" }, client.get_cache("issue-details:PROJ-1"))
	end)

	it("an unknown write scope clears the whole provider cache", function()
		client.set_cache("issue-details:PROJ-1", { title = "Issue" })
		client.set_cache("projects:list", { items = { "PROJ" } })

		client.request("POST", "/project", { key = "NEW" }, function() end)

		assert.is_nil(client.get_cache("issue-details:PROJ-1"))
		assert.is_nil(client.get_cache("projects:list"))
	end)

	it("an empty-statement write does not clear anything", function()
		-- The bulkfetch and search endpoints never invalidate.
		client.set_cache("issue-details:PROJ-1", { title = "Issue" })

		client.request("POST", "/issue/bulkfetch", { issueIdsOrKeys = { "PROJ-1" } }, function() end)

		assert.are.same({ title = "Issue" }, client.get_cache("issue-details:PROJ-1"))
	end)
end)
