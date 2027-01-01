local git = require("atlas.core.git")

describe("core.git push_branch", function()
	local original_run, args

	before_each(function()
		original_run = git.run
		git.run = function(value, _, done)
			args = value
			done({ code = 0, stdout = "", stderr = "" })
			return { cancel = function() end }
		end
	end)

	after_each(function()
		git.run = original_run
	end)

	it("sets the upstream only when asked", function()
		git.push_branch("/repo", "feature", "fork", function() end, { set_upstream = true })
		assert.same({ "push", "--progress", "-u", "fork", "feature" }, args)

		git.push_branch("/repo", "feature", "fork", function() end)
		assert.same({ "push", "--progress", "fork", "feature" }, args)
	end)
end)
