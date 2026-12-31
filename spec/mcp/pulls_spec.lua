local tools = require("atlas.mcp.tools")
local utils = require("atlas.mcp.tools.utils")

local comment_tool
for _, tool in ipairs(tools) do
	if tool.name == "atlas_pulls_comment" then
		comment_tool = tool
	end
end

describe("atlas_pulls_comment", function()
	local saved, provider, added, refreshed

	---@param args table
	---@return any value
	---@return string|nil err
	local function call(args)
		local value, err
		comment_tool.call(vim.tbl_extend("force", { ref = "#7" }, args), { cwd = "/repo" }, function(...)
			value, err = ...
		end)
		return value, err
	end

	before_each(function()
		saved = {
			target = utils.target,
			diff_module = package.loaded["atlas.pulls.diff"],
		}
		added, refreshed = nil, nil
		provider = {
			name = "GitHub",
			capabilities = {
				core = {
					fetch_by_refs = function(_, _, done)
						done({
							{
								id = "7",
								provider = "github",
								repo_full_name = "owner/repo",
								source = { commit_hash = "head" },
							},
						})
					end,
				},
				comments = {
					add_comment = function(_, body, opts, done)
						added = { body = body, opts = opts }
						done({ id = 99, body = body, created_at = "2026-12-31T00:00:00Z" })
					end,
				},
				reviews = {
					fetch = function(_, _, done)
						done({ review = { id = "review_1", pending = false }, comments = { { id = 5, body = "Why?" } } })
					end,
					submit_review = function() end,
				},
			},
		}
		---@diagnostic disable-next-line: duplicate-set-field
		utils.target = function(_, _, _, done)
			done({ provider = "github", id = "7", repo_full_name = "owner/repo" }, provider)
		end
		package.loaded["atlas.pulls.diff"] = {
			refresh = function(changed)
				refreshed = changed
			end,
		}
	end)

	after_each(function()
		utils.target = saved.target
		package.loaded["atlas.pulls.diff"] = saved.diff_module
	end)

	it("adds a suggestion to the pending review", function()
		local value, err =
			call({ file = "a.lua", start_line = 3, end_line = 10, body = "Simpler?", suggestion = "x\n" })
		assert.is_nil(err)
		assert.equal(99, value.id)
		assert.equal("Simpler?\n\n```suggestion\nx\n```", added.body)
		assert.same({ path = "a.lua", to = 10, start_to = 3, commit_hash = "head" }, added.opts.inline)
		assert.is_true(added.opts.pending)
	end)

	it("replies to a review comment", function()
		local _, err = call({ reply_to = "5", body = "Agreed" })
		assert.is_nil(err)
		assert.equal(5, added.opts.parent.id)
	end)

	it("refreshes open diffs of the pull request", function()
		call({ file = "a.lua", start_line = 3, body = "Nice" })
		assert.equal("7", refreshed.id)
	end)
end)
