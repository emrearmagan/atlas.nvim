local client = require("atlas.providers.github.client")
local config = require("atlas.config")

describe("GitHub client host routing", function()
	local original, options, calls

	before_each(function()
		original = { gh_host = vim.env.GH_HOST }
		options, calls = {}, {}
		vim.env.GH_HOST = nil
		config.options = { providers = { github = options } }
		stub(vim.fn, "executable", 1)
		stub(vim, "system", function(cmd, opts)
			table.insert(calls, { cmd = cmd, opts = opts })
			return {}
		end)
	end)

	after_each(function()
		vim.env.GH_HOST = original.gh_host
	end)

	it("routes requests to the hostname, then GH_HOST, then github.com without changing either", function()
		for _, case in ipairs({
			{ hostname = " GitHub.Company.com ", gh_host = "other.example.com", expected = "github.company.com" },
			{ gh_host = "github.company.com", expected = "github.company.com" },
			{ expected = "github.com" },
		}) do
			options.hostname, vim.env.GH_HOST = case.hostname, case.gh_host
			local args = { "api", "user" }
			client.gh(args, function() end)

			assert.same({ "gh", "api", "user" }, calls[#calls].cmd)
			assert.are.equal(case.expected, calls[#calls].opts.env.GH_HOST)
			assert.are.equal(case.expected ~= "github.com", client.is_enterprise_server())
			assert.same({ "api", "user" }, args)
			assert.are.equal(case.gh_host, vim.env.GH_HOST)
		end
	end)

	it("strips the protocol and path from the hostname", function()
		for _, hostname in ipairs({
			"https://github.company.com",
			"HTTPS://GitHub.Company.com/",
			" github.company.com/owner/repo ",
		}) do
			options.hostname = hostname
			assert.are.equal("github.company.com", client.hostname())
		end
	end)
end)
