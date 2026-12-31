local client = require("atlas.providers.github.client")
local git = require("atlas.core.git")
local issues = require("atlas.issues.providers.github.api.issues")
local prompt = require("atlas.ui.prompt")

describe("GitHub search completion", function()
	local requested
	local types_by_repo

	---@param local_repo string|nil
	---@param default string
	---@return fun(query: string): string[]
	local function open(local_repo, default)
		stub(git, "local_repository", function(_, on_done)
			on_done(local_repo and { provider = "github", repo_full_name = local_repo } or nil)
		end)
		stub(issues, "list_issue_types", function(slug, on_done)
			table.insert(requested, slug)
			local names = types_by_repo[slug]
			on_done(names and vim.tbl_map(function(name)
				return { name = name }
			end, names) or nil, names == nil and "not found" or nil)
		end)
		local complete
		stub(prompt, "open", function(opts)
			complete = opts.complete
		end)
		package.loaded["atlas.providers.github.completion.search"] = nil
		require("atlas.providers.github.completion.search").edit(default, function() end)
		return function(query)
			local cmdline = "AtlasGitHubSearch " .. query
			return complete("", cmdline, #cmdline)
		end
	end

	before_each(function()
		requested = {}
		types_by_repo = {}
		client.clear_cache()
	end)

	it("suggests the default issue types without a repository", function()
		local complete = open(nil, "is:issue ")

		assert.same({ "type:Bug", "type:Feature", "type:Task" }, complete("is:issue type:"))
		assert.same({}, requested)
	end)

	it("suggests the local repository's types and quotes names with spaces", function()
		types_by_repo["owner/local"] = { "Bug", "User Story" }
		local complete = open("owner/local", "is:issue ")
		assert.same({ "owner/local" }, requested)

		assert.same({ 'type:"User Story"', "type:Bug" }, complete("type:"))
		assert.same({ 'type:"User Story"' }, complete('type:"us'))
		assert.same({ "owner/local" }, requested)
	end)

	it("prefers the repository named in the query and fetches it once", function()
		types_by_repo["owner/local"] = { "Bug" }
		types_by_repo["owner/other"] = { "Task", "Epic" }
		local complete = open("owner/local", "repo:owner/other is:issue ")

		assert.same({ "type:Epic" }, complete("repo:owner/other type:Ep"))
		complete("repo:owner/other type:")
		assert.same({ "owner/other" }, requested)
	end)

	it("fetches on demand when the search did not start as an issue search", function()
		types_by_repo["owner/local"] = { "Epic" }
		local complete = open("owner/local", "is:open ")
		assert.same({}, requested)

		assert.same({ "type:Bug", "type:Feature", "type:Task" }, complete("is:issue type:"))
		assert.same({ "owner/local" }, requested)
		assert.same({ "type:Epic" }, complete("is:issue type:"))
	end)

	it("suggests no issue types for pull request searches", function()
		types_by_repo["owner/local"] = { "Bug" }
		local complete = open("owner/local", "is:pr is:open ")

		assert.same({}, complete("is:pr type:"))
		assert.same({}, requested)
		complete("is:private type:")
		assert.same({ "owner/local" }, requested)
	end)

	it("keeps the defaults when the types cannot be loaded", function()
		local complete = open("owner/missing", "is:issue ")

		assert.same({ "type:Bug", "type:Feature", "type:Task" }, complete("type:"))
	end)
end)
