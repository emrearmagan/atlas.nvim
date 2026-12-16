local config = require("atlas.config")

local client_name = "atlas.providers.linear.client"
local links_name = "atlas.providers.linear.links"

---@param key string
local function issue(key)
	return { identifier = key, title = "Title " .. key, url = "https://linear.app/acme/issue/" .. key }
end

describe("Linear links", function()
	local original_options, original_client, original_links
	local links, calls, cache, response

	before_each(function()
		original_options = config.options
		original_client = package.loaded[client_name]
		original_links = package.loaded[links_name]
		config.options = { providers = { linear = { token = "token" }, github = {} } }
		calls, cache = {}, {}
		response = { issue = {} }
		package.loaded[client_name] = {
			get_cache = function(key)
				return cache[key], cache[key] ~= nil
			end,
			set_cache = function(key, value)
				cache[key] = value
			end,
			graphql = function(query, variables, on_done)
				table.insert(calls, { query = query, variables = variables })
				on_done(response, nil)
			end,
		}
		package.loaded[links_name] = nil
		links = require(links_name)
	end)

	after_each(function()
		config.options = original_options
		package.loaded[client_name] = original_client
		package.loaded[links_name] = original_links
	end)

	it("maps parent, sub-issues, relations both ways and attachments", function()
		local result = links.to_links({
			parent = issue("ENG-1"),
			children = { nodes = { issue("ENG-3") } },
			relations = {
				nodes = {
					{ type = "blocks", relatedIssue = issue("ENG-4") },
					{ type = "related", relatedIssue = issue("ENG-5") },
					{ type = "duplicate", relatedIssue = issue("ENG-6") },
				},
			},
			inverseRelations = {
				nodes = {
					{ type = "blocks", issue = issue("ENG-7") },
					{ type = "duplicate", issue = issue("ENG-8") },
				},
			},
			attachments = {
				nodes = {
					{ url = "https://github.com/acme/app/pull/12", title = "Fix login" },
					{ url = "https://example.com/doc", title = vim.NIL },
				},
			},
		})

		assert.same(
			{
				{ "ENG-1", "parent" },
				{ "ENG-3", "sub-issue" },
				{ "ENG-4", "blocks" },
				{ "ENG-5", "relates to" },
				{ "ENG-6", "duplicates" },
				{ "ENG-7", "blocked by" },
				{ "ENG-8", "duplicated by" },
				{ "acme/app#12", "linked" },
				{ "https://example.com/doc", "linked" },
			},
			vim.tbl_map(function(link)
				return { link.key, link.relationship }
			end, result)
		)
		assert.same({
			url = "https://linear.app/acme/issue/ENG-1",
			key = "ENG-1",
			title = "Title ENG-1",
			relationship = "parent",
		}, result[1])
		assert.equal("Fix login", result[8].title)
		assert.is_nil(result[9].title)
	end)

	it("returns no links for an issue without any", function()
		assert.same({}, links.to_links({ parent = vim.NIL, children = { nodes = {} } }))
	end)

	it("fetches by identifier and caches under the issue prefix", function()
		response = { issue = { parent = issue("ENG-1") } }
		local result
		links.fetch("issue", { key = "ENG-2" }, nil, function(value)
			result = value
		end)
		assert.equal("ENG-2", calls[1].variables.id)
		assert.equal("ENG-1", result[1].key)
		assert.same(result, cache["linear:issue:ENG-2:links"])

		links.fetch("issue", { key = "ENG-2" }, nil, function() end)
		assert.equal(1, #calls)
		links.fetch("issue", { key = "ENG-2" }, { force_refresh = true }, function() end)
		assert.equal(2, #calls)
	end)

	it("reports a missing issue", function()
		response = { issue = vim.NIL }
		local result, err = {}, nil
		links.fetch("issue", { key = "ENG-9" }, nil, function(value, message)
			result, err = value, message
		end)
		assert.is_nil(result)
		assert.equal("Linear issue not found: ENG-9", err)
	end)
end)
