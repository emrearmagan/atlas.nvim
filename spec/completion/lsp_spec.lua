local modules = {
	"atlas.completion",
	"atlas.completion.sources",
	"atlas.core.keymaps",
	"atlas.core.logger",
	"atlas.lsp",
	"atlas.lsp.server",
	"atlas.providers",
}

describe("LSP completion", function()
	local saved, completion, server, lines, state, warnings, tick

	before_each(function()
		saved = {}
		for _, name in ipairs(modules) do
			saved[name] = package.loaded[name]
			package.loaded[name] = nil
		end
		warnings = {}
		lines = {}
		state = nil
		package.loaded["atlas.core.keymaps"] = {}
		package.loaded["atlas.core.logger"] = {
			logwarn = function(message, context)
				warnings[#warnings + 1] = { message, context }
			end,
		}
		package.loaded["atlas.completion.sources"] = {
			emojis = { triggers = { ":" }, complete = function() end },
		}
		package.loaded["atlas.providers"] = {
			list = function()
				return {
					{ capabilities = { completion = { users = { triggers = { "@" } } } } },
					{ capabilities = { completion = { pulls = { triggers = { "!" } } } } },
					{},
				}
			end,
		}
		package.loaded["atlas.lsp"] = {
			buffer = function()
				return state and 1 or nil, state and { completion = state } or nil
			end,
		}
		vim.api.nvim_buf_get_lines = function(_, row)
			return { lines[row + 1] }
		end
		tick = 1
		vim.api.nvim_buf_get_changedtick = function()
			return tick
		end
		vim.api.nvim_buf_is_valid = function()
			return true
		end
		completion = require("atlas.completion")
		server = require("atlas.lsp.server")
	end)

	after_each(function()
		vim.api.nvim_buf_get_lines = nil
		vim.api.nvim_buf_get_changedtick = nil
		vim.api.nvim_buf_is_valid = nil
		for _, name in ipairs(modules) do
			package.loaded[name] = saved[name]
		end
	end)

	---@param items AtlasCompletionItem[]|nil
	---@param err string|nil
	local function source(triggers, items, err, opts)
		opts = opts or {}
		return {
			triggers = triggers,
			complete = function(_, query, done, request)
				opts.query = query
				opts.request = request
				done(items, err)
			end,
		}
	end

	local function request(row, col)
		local result
		completion.handle(
			{ textDocument = { uri = "atlas://form/1/form.md" }, position = { line = row, character = col } },
			function(_, value)
				result = value
			end
		)
		return result
	end

	it("collects the trigger characters of shared and provider sources", function()
		assert.are.same({ "!", ":", "@" }, completion.trigger_characters())
	end)

	it("only matches triggers that start a word", function()
		assert.are.same({ 6, "12", "#" }, { completion.match_trigger("Fixes #12", { "#" }) })
		assert.are.same({ 1, "", "#" }, { completion.match_trigger("(#", { "#" }) })
		assert.is_nil(completion.match_trigger("issue#12", { "#" }))
		assert.is_nil(completion.match_trigger("#12 done", { "#" }))
	end)

	it("replaces the typed reference and filters by number and title", function()
		lines = { "Title", "Fixes ü #lo" }
		state = {
			context = { provider = "github" },
			sources = {
				{
					name = "issues",
					source = source({ "#" }, {
						{
							label = "#42 Fix login",
							icon = "I",
							icon_hl = "AtlasIssueOpen",
							insert_text = "#42",
							filter_text = "42 Fix login",
						},
					}),
				},
				{ name = "pulls", source = source({ "#" }, { { label = "#7", insert_text = "#7" } }) },
				{ name = "users", source = source({ "@" }, { { label = "@alice", insert_text = "@alice" } }) },
			},
		}

		local result = request(1, #lines[2])

		assert.is_true(result.isIncomplete)
		assert.are.same({
			{
				label = "#42 Fix login",
				kind_icon = "I",
				kind_hl = "AtlasIssueOpen",
				cmp = { kind_text = "I", kind_hl_group = "AtlasIssueOpen" },
				kind = 18,
				filterText = "#42 Fix login",
				sortText = "00001",
				textEdit = {
					range = { start = { line = 1, character = 9 }, ["end"] = { line = 1, character = 12 } },
					newText = "#42",
				},
			},
			{
				label = "#7",
				kind = 18,
				filterText = "#7",
				sortText = "00002",
				textEdit = {
					range = { start = { line = 1, character = 9 }, ["end"] = { line = 1, character = 12 } },
					newText = "#7",
				},
			},
		}, result.items)
	end)

	it("passes the typed query and a staleness check to the source", function()
		local opts = {}
		lines = { "cc @al" }
		state = {
			context = { provider = "github" },
			sources = {
				{
					name = "users",
					source = source({ "@" }, { { label = "@alice", insert_text = "@alice" } }, nil, opts),
				},
			},
		}

		local result = request(0, 6)

		assert.is_true(result.isIncomplete)
		assert.are.equal("al", opts.query)
		assert.is_false(opts.request.stale())
		tick = 2
		assert.is_true(opts.request.stale())
		assert.are.equal("@alice", result.items[1].filterText)
		assert.are.equal(1, result.items[1].kind)
	end)

	it("returns the remaining sources when one fails", function()
		lines = { "#" }
		state = {
			context = { provider = "github" },
			sources = {
				{ name = "issues", source = source({ "#" }, nil, "rate limited") },
				{ name = "pulls", source = source({ "#" }, { { label = "#7", insert_text = "#7" } }) },
			},
		}

		local result = request(0, 1)

		assert.are.equal(1, #result.items)
		assert.are.same({ "Completion source failed", { source = "issues", error = "rate limited" } }, warnings[1])
	end)

	it("returns nothing when disabled for the row or without a trigger", function()
		lines = { "Title #", "plain text" }
		state = {
			context = { provider = "github" },
			sources = { { name = "issues", source = source({ "#" }, { { label = "#1", insert_text = "#1" } }) } },
			enabled = function(row)
				return row > 1
			end,
		}

		assert.are.same({ isIncomplete = false, items = {} }, request(0, 7))
		assert.are.same({ isIncomplete = false, items = {} }, request(1, 10))
		state = nil
		assert.are.same({ isIncomplete = false, items = {} }, request(0, 7))
	end)

	describe("server", function()
		local exits, client, slow

		before_each(function()
			exits, slow = {}, {}
			client = server.create({
				name = "test",
				capabilities = function()
					return { completionProvider = { triggerCharacters = { "#" } } }
				end,
				handlers = {
					slow = function(_, done)
						slow.done = done
						return {
							cancel = function()
								slow.cancelled = true
							end,
						}
					end,
					broken = function()
						error("boom")
					end,
				},
			})({
				on_exit = function(code, signal)
					exits[#exits + 1] = { code, signal }
				end,
			})
		end)

		local function call(method)
			local response, replied
			local ok, id = client.request(method, {}, function(err, result, request_id)
				response = { err = err, result = result, id = request_id }
			end, function(request_id)
				replied = request_id
			end)
			return ok, id, response, replied
		end

		it("initializes, answers unknown methods and reports handler errors", function()
			local ok, id, response, replied = call("initialize")
			assert.is_true(ok)
			assert.are.equal(id, replied)
			assert.are.same({ completionProvider = { triggerCharacters = { "#" } } }, response.result.capabilities)
			assert.are.equal(-32601, select(3, call("textDocument/hover")).err.code)
			assert.are.equal(-32603, select(3, call("broken")).err.code)
		end)

		it("cancels pending requests and ignores late results", function()
			local _, id, response = call("slow")
			assert.is_nil(response)
			local cancelled
			client.request("slow", {}, function(err)
				cancelled = err
			end)
			client.notify("$/cancelRequest", { id = id + 1 })
			assert.is_true(slow.cancelled)
			assert.are.equal(-32800, cancelled.code)
			slow.done(nil, "late")
			assert.are.equal(-32800, cancelled.code)
		end)

		it("shuts down and exits once", function()
			assert.is_nil(select(3, call("shutdown")).err)
			client.notify("exit")
			client.terminate()
			assert.is_true(client.is_closing())
			assert.are.same({ { 0, 0 } }, exits)
			assert.is_false(client.request("initialize", {}, function() end))
			assert.is_false(client.notify("exit"))
		end)
	end)
end)
