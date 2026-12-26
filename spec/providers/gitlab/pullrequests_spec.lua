local module_name = "atlas.pulls.providers.gitlab.api.pullrequests"
local client_name = "atlas.providers.gitlab.client"

describe("gitlab pull request summaries", function()
	local api, calls

	before_each(function()
		calls = {}
		package.loaded[module_name] = nil
		package.loaded[client_name] = nil
		package.preload[client_name] = function()
			return {
				graphql = function(query, variables, callback)
					table.insert(calls, { query = query, variables = variables })
					local nodes = {}
					for _, iid in ipairs(variables.iids or {}) do
						table.insert(nodes, {
							node_id = "gid://gitlab/MergeRequest/" .. iid,
							iid = iid,
							title = "Merge request " .. iid,
						})
					end
					callback({
						project = {
							mergeRequests = { nodes = nodes },
						},
					}, nil)
				end,
				get_cache = function()
					return nil
				end,
				set_cache = function() end,
			}
		end
		api = require(module_name)
	end)

	after_each(function()
		package.preload[client_name] = nil
		package.loaded[client_name] = nil
		package.loaded[module_name] = nil
	end)

	---@param ids integer[]
	---@return PullRequest[]
	local function fetch(ids)
		local refs = {}
		for _, id in ipairs(ids) do
			table.insert(refs, { id = id, repo_full_name = "group/project" })
		end
		local result
		api.fetch_by_refs(refs, { force_refresh = true }, function(pulls)
			result = pulls
		end)
		return result
	end

	it("bounds the page size to the number of requested merge requests", function()
		local pulls = fetch({ 7 })

		assert.equal(1, #calls)
		assert.equal(1, calls[1].variables.first)
		assert.same({ "7" }, calls[1].variables.iids)
		assert.equal(1, #pulls)
		assert.equal(7, pulls[1].id)
	end)

	it("keeps the page size at the requested count for a small list", function()
		fetch({ 3, 1, 2 })

		assert.equal(1, #calls)
		assert.equal(3, calls[1].variables.first)
		assert.same({ "1", "2", "3" }, calls[1].variables.iids)
	end)

	it("splits a large list into batches that stay under the complexity limit", function()
		local ids = {}
		for index = 1, 120 do
			table.insert(ids, index)
		end

		local pulls = fetch(ids)

		assert.equal(3, #calls)
		local total = 0
		for _, call in ipairs(calls) do
			assert.is_true(call.variables.first <= 50)
			assert.equal(#call.variables.iids, call.variables.first)
			total = total + #call.variables.iids
		end
		assert.equal(120, total)
		assert.equal(120, #pulls)
	end)

	it("does not split a list that fits in one batch", function()
		fetch({ 1, 2, 3, 4, 5 })

		assert.equal(1, #calls)
		assert.equal(5, calls[1].variables.first)
	end)
end)
