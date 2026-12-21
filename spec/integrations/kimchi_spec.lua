local config = require("atlas.config")
local core_git = require("atlas.core.git")
local core_notify = require("atlas.core.notify")
local checkout = require("atlas.core.git.checkout")

-- ---------------------------------------------------------------------------
-- vim stub extensions used by the integration (not covered by spec/support)
-- ---------------------------------------------------------------------------

vim.list_contains = vim.list_contains
	or function(list, value)
		for _, item in ipairs(list) do
			if item == value then
				return true
			end
		end
		return false
	end

local autocmds = {}
local current_buf = 555
local valid_tabpages = { [7] = true }
local tab_wins = { [7] = { 70 } }
local win_bufs = { [70] = current_buf }

vim.api.nvim_create_autocmd = function(_, opts)
	autocmds[#autocmds + 1] = opts
	return #autocmds
end
vim.api.nvim_get_current_buf = function()
	return current_buf
end
vim.api.nvim_tabpage_is_valid = function(tabpage)
	return valid_tabpages[tabpage] == true
end
vim.api.nvim_tabpage_list_wins = function(tabpage)
	return tab_wins[tabpage] or {}
end
vim.api.nvim_win_get_buf = function(win)
	return win_bufs[win]
end
vim.fn.mode = function()
	return "n"
end

--- Fire a recorded atlas `User` autocmd by pattern.
---@param pattern string
---@param data table
local function emit(pattern, data)
	for _, opts in ipairs(autocmds) do
		if opts.pattern == pattern then
			opts.callback({ data = data })
		end
	end
end

-- ---------------------------------------------------------------------------
-- Fakes
-- ---------------------------------------------------------------------------

local notifications = { warn = {}, error = {} }

local kimchi_terminal = { calls = {} }
kimchi_terminal.is_running = function()
	return false
end
kimchi_terminal.open = function(cfg)
	kimchi_terminal.calls[#kimchi_terminal.calls + 1] = { op = "open", cfg = cfg }
end
kimchi_terminal.send = function(text, paste)
	kimchi_terminal.calls[#kimchi_terminal.calls + 1] = { op = "send", text = text, paste = paste }
end
kimchi_terminal.focus = function(cfg)
	kimchi_terminal.calls[#kimchi_terminal.calls + 1] = { op = "focus", cfg = cfg }
end

local function install_kimchi_stubs()
	package.preload["kimchi"] = function()
		return {
			get_config = function()
				return { binary_path = "kimchi", binary_args = {}, terminal = { width_ratio = 0.35 }, keymaps = {} }
			end,
		}
	end
	package.preload["kimchi.terminal"] = function()
		return kimchi_terminal
	end
	package.loaded["kimchi"] = nil
	package.loaded["kimchi.terminal"] = nil
end

local function remove_kimchi_stubs()
	package.preload["kimchi"] = nil
	package.preload["kimchi.terminal"] = nil
	package.loaded["kimchi"] = nil
	package.loaded["kimchi.terminal"] = nil
end

-- Scripted git runner: answers each command from `responses`, keyed by the
-- joined arguments. Records every invocation.
---@param responses table<string, { code: integer, stdout: string, stderr: string }>
---@return string[][] calls
local function fake_git(responses)
	local calls = {}
	core_git.run = function(args, _, on_done)
		table.insert(calls, args)
		local response = responses[table.concat(args, " ")] or { code = 0, stdout = "", stderr = "" }
		on_done({ code = response.code, stdout = response.stdout or "", stderr = response.stderr or "" })
		return { cancel = function() end }
	end
	return calls
end

local function merge_base_calls(calls, root, base, head)
	for _, args in ipairs(calls) do
		if args[3] == "merge-base" and args[1] == "-C" and args[2] == root and args[4] == base and args[5] == head then
			return true
		end
	end
	return false
end

local kimchi_integration

local original_notify = { warn = core_notify.warn, error = core_notify.error }
local original_git_run = core_git.run
local original_checkout_resolve = checkout.resolve_repo_path_for_pr

local PR = {
	id = 42,
	title = "Add retry logic",
	state = "open",
	provider = "gitlab",
	author = { name = "Alice" },
	repo_full_name = "castai/kubecast",
	link = { html = "https://gitlab.com/castai/kubecast/-/merge_requests/42" },
	source = { branch = "feat/retry", commit_hash = "srcsha" },
	destination = { branch = "main", commit_hash = "dstsha" },
}

local NUMSTAT = "10\t2\tservices/users/retry.go\n-\t-\tlogo.png\n"
local PATCH = "--- a/services/users/retry.go\n+++ b/services/users/retry.go\n@@ -1,2 +1,2 @@\n-old\n+new\n"

require("atlas.integrations.kimchi") -- ensure the module compiles under the stub before patching

describe("atlas.integrations.kimchi", function()
	before_each(function()
		notifications = { warn = {}, error = {} }
		kimchi_terminal.calls = {}
		core_notify.warn = function(message)
			notifications.warn[#notifications.warn + 1] = message
		end
		core_notify.error = function(message)
			notifications.error[#notifications.error + 1] = message
		end

		config.options = {
			pulls = { custom_actions = { { id = "user_action", label = "User action", run = function() end } } },
			keymaps = { pulls = { custom = { { key = "gx", desc = "User keymap", callback = function() end } } } },
			integrations = {
				kimchi = { enabled = true, file_key = "<leader>okA", mr_key = "<leader>okM" },
			},
		}

		install_kimchi_stubs()
		package.loaded["atlas.integrations.kimchi"] = nil
		kimchi_integration = require("atlas.integrations.kimchi")
	end)

	after_each(function()
		core_notify.warn = original_notify.warn
		core_notify.error = original_notify.error
		core_git.run = original_git_run
		checkout.resolve_repo_path_for_pr = original_checkout_resolve
		remove_kimchi_stubs()
	end)

	describe("build_payload", function()
		it("renders the header, description, file list and patch", function()
			local payload = kimchi_integration.build_payload(PR, { description = "Adds retries." }, NUMSTAT, PATCH)

			assert.truthy(payload:find("Title: Add retry logic"))
			assert.truthy(payload:find("MR: 42 %(open%)"))
			assert.truthy(payload:find("URL: https://gitlab.com/castai/kubecast/"))
			assert.truthy(payload:find("Author: Alice"))
			assert.truthy(payload:find("Branch: feat/retry %-> main"))
			assert.truthy(payload:find("Description:\nAdds retries%."))
			assert.truthy(payload:find("Changed files %(2%):"))
			assert.truthy(payload:find("%- services/users/retry.go %(%+10 / %-2%)"))
			assert.truthy(payload:find("%- logo.png %(binary%)"))
			assert.truthy(payload:find("Unified diff"))
			assert.truthy(payload:find("%-old"))
			assert.truthy(payload:find("%+new"))
		end)

		it("omits the description and file list when missing", function()
			local payload = kimchi_integration.build_payload(PR, nil, nil, nil)
			assert.falsy(payload:find("Description:"))
			assert.falsy(payload:find("Changed files"))
			assert.falsy(payload:find("Unified diff"))
		end)

		it("uses PR wording for GitHub pull requests", function()
			local github_pr = vim.tbl_extend("force", PR, { provider = "github" })
			local payload = kimchi_integration.build_payload(github_pr, nil, nil, nil)
			assert.truthy(payload:find("PR: 42"))
		end)

		it("truncates large diffs at the cap with a notice", function()
			local lines = {}
			for index = 1, 1600 do
				lines[index] = "line " .. index
			end
			local large_patch = table.concat(lines, "\n") .. "\n"
			local payload = kimchi_integration.build_payload(PR, nil, nil, large_patch)
			assert.truthy(payload:find("%(diff truncated: showing first 1500 of 1600 lines%)"))
		end)
	end)

	describe("setup", function()
		it("registers nothing when disabled", function()
			assert.is_false(kimchi_integration.setup({ enabled = false }))
			assert.equals(1, #config.options.pulls.custom_actions)
			assert.equals(1, #config.options.keymaps.pulls.custom)
		end)

		it("registers actions and keymaps, preserving user entries", function()
			assert.is_true(kimchi_integration.setup(config.options.integrations.kimchi))

			local ids, actions = {}, config.options.pulls.custom_actions
			assert.equals(3, #actions)
			for _, action in ipairs(actions) do
				ids[action.id or action.label] = true
			end
			assert.truthy(ids["kimchi_ask_mr"])
			assert.truthy(ids["kimchi_ask_file"])
			assert.truthy(ids["user_action"])

			local keymaps = config.options.keymaps.pulls.custom
			assert.equals(3, #keymaps)
			local descs = {}
			for _, mapping in ipairs(keymaps) do
				descs[mapping.desc] = true
			end
			assert.truthy(descs["Kimchi: ask about current file (visual: selected lines)"])
			assert.truthy(descs["Kimchi: ask about this MR"])
			assert.truthy(descs["User keymap"])

			for _, mapping in ipairs(keymaps) do
				if mapping.desc == "Kimchi: ask about current file (visual: selected lines)" then
					assert.equals("n", mapping.mode[1])
					assert.equals("x", mapping.mode[2])
				end
			end
		end)

		it("is idempotent across repeated setup", function()
			kimchi_integration.setup(config.options.integrations.kimchi)
			kimchi_integration.setup(config.options.integrations.kimchi)
			assert.equals(3, #config.options.pulls.custom_actions)
			assert.equals(3, #config.options.keymaps.pulls.custom)
		end)
	end)

	describe("visual selection", function()
		local blob = table.concat({
			"code line 1",
			"code line 2",
			"code line 3",
			"code line 4",
			"code line 5",
			"code line 6",
			"code line 7",
			"code line 8",
			"code line 9",
			"code line 10",
			"code line 11",
			"code line 12",
			"code line 13",
			"code line 14",
			"code line 15",
		}, "\n") .. "\n"
		local selection = { file = { path = "services/users/retry.go" }, side = "RIGHT", first = 12, last = 13 }
		local lines_patch =
			"@@ -10,7 +10,7 @@\n ctx\n-removed\n+added\n ctx2\n@@ -100,2 +100,2 @@\n far\n-far2\n+far3\n"

		local function fake_session(pr_range)
			return {
				full_range = { root = "/repo", base_revision = "mergebase", head_revision = "headsha" },
				range = { root = "/repo", base_revision = "mergebase", head_revision = "headsha" },
				pr_range = pr_range,
			}
		end

		it("builds a payload with marked lines and overlapping hunks only", function()
			local payload = kimchi_integration.build_lines_payload(
				PR,
				nil,
				selection.file,
				selection.side,
				12,
				13,
				{ "12: code line 12", "13: code line 13" },
				lines_patch
			)
			assert.truthy(payload:find("File: services/users/retry.go"))
			assert.truthy(payload:find("Selection: new side, lines 12%-13"))
			assert.truthy(payload:find("12: code line 12"))
			assert.truthy(payload:find("Diff hunks containing the selection"))
			assert.truthy(payload:find("@@ %-10,7 %+10,7 @@"))
			assert.falsy(payload:find("@@ %-100,2 %+100,2 @@"))
		end)

		it("sends the selection from the head blob in visual mode", function()
			kimchi_integration.setup(config.options.integrations.kimchi)
			vim.fn.mode = function()
				return "v"
			end
			fake_git({
				["-C /repo show headsha:services/users/retry.go"] = { code = 0, stdout = blob },
				["-C /repo merge-base mergebase headsha"] = { code = 0, stdout = "mergebase\n" },
				["-C /repo diff --numstat mergebase headsha -- services/users/retry.go"] = {
					code = 0,
					stdout = NUMSTAT,
				},
				["-C /repo diff mergebase headsha -- services/users/retry.go"] = { code = 0, stdout = lines_patch },
			})

			local keymap
			for _, mapping in ipairs(config.options.keymaps.pulls.custom) do
				if mapping.desc == "Kimchi: ask about current file (visual: selected lines)" then
					keymap = mapping
				end
			end
			keymap.callback({
				pr = PR,
				details = nil,
				session = fake_session(function(_, _, _, first, last)
					return first, last
				end),
				viewer = { renderer = {
					get_selection = function()
						return selection, nil
					end,
				} },
			})

			assert.equals(0, #notifications.error)
			local payload
			for _, call in ipairs(kimchi_terminal.calls) do
				if call.op == "send" then
					payload = call.text
				end
			end
			assert.truthy(payload:find("12: code line 12"))
			assert.truthy(payload:find("13: code line 13"))
			assert.falsy(payload:find("code line 5"))
		end)

		it("warns when the selection cannot be mapped to pull request lines", function()
			kimchi_integration.setup(config.options.integrations.kimchi)
			vim.fn.mode = function()
				return "v"
			end
			fake_git({
				["-C /repo show headsha:services/users/retry.go"] = { code = 0, stdout = blob },
			})

			local keymap
			for _, mapping in ipairs(config.options.keymaps.pulls.custom) do
				if mapping.desc == "Kimchi: ask about current file (visual: selected lines)" then
					keymap = mapping
				end
			end
			keymap.callback({
				pr = PR,
				details = nil,
				session = fake_session(function()
					return nil, nil
				end),
				viewer = { renderer = {
					get_selection = function()
						return selection, nil
					end,
				} },
			})

			assert.equals(1, #notifications.warn)
			assert.truthy(notifications.warn[1]:find("Cannot map"))
			assert.is_nil(kimchi_terminal.calls[1])
		end)
	end)

	describe("asking Kimchi", function()
		it("sends the current file diff from a tracked diff session", function()
			kimchi_integration.setup(config.options.integrations.kimchi)
			emit("AtlasDiffOpened", {
				tabpage = 7,
				root = "/repo",
				base_revision = "mergebase",
				head_revision = "headsha",
				path = "services/users/retry.go",
			})

			local calls = fake_git({
				["-C /repo merge-base mergebase headsha"] = { code = 0, stdout = "mergebase\n" },
				["-C /repo diff --numstat mergebase headsha -- services/users/retry.go"] = {
					code = 0,
					stdout = NUMSTAT,
				},
				["-C /repo diff mergebase headsha -- services/users/retry.go"] = { code = 0, stdout = PATCH },
			})

			local keymap
			for _, mapping in ipairs(config.options.keymaps.pulls.custom) do
				if mapping.desc == "Kimchi: ask about current file (visual: selected lines)" then
					keymap = mapping
				end
			end
			keymap.callback({ pr = PR, details = nil, buf = current_buf })

			assert.equals(0, #notifications.error)
			local sent = {}
			for _, call in ipairs(kimchi_terminal.calls) do
				if call.op == "send" then
					sent = call
				end
			end
			assert.equals(true, sent.paste)
			assert.truthy(sent.text:find("services/users/retry.go"))
			assert.truthy(sent.text:find("%-old"))
			assert.truthy(merge_base_calls(calls, "/repo", "mergebase", "headsha"))
		end)

		it("sends the whole MR from PR commit hashes when no session is tracked", function()
			kimchi_integration.setup(config.options.integrations.kimchi)
			checkout.resolve_repo_path_for_pr = function(_, _, on_done)
				on_done("/repo", nil)
			end

			local calls = fake_git({
				["-C /repo merge-base dstsha srcsha"] = { code = 0, stdout = "mergebase\n" },
				["-C /repo diff --numstat mergebase srcsha"] = { code = 0, stdout = NUMSTAT },
				["-C /repo diff mergebase srcsha"] = { code = 0, stdout = PATCH },
			})

			local action
			for _, entry in ipairs(config.options.pulls.custom_actions) do
				if entry.id == "kimchi_ask_mr" then
					action = entry
				end
			end
			local result
			action.run(PR, { repo_path = nil }, function(ok, message)
				result = { ok = ok, message = message }
			end)

			assert.equals(0, #notifications.error)
			assert.truthy(result.ok)
			assert.equals("Sent to Kimchi", result.message)
			assert.truthy(merge_base_calls(calls, "/repo", "dstsha", "srcsha"))
			local payload
			for _, call in ipairs(kimchi_terminal.calls) do
				if call.op == "send" then
					payload = call.text
				end
			end
			assert.truthy(payload:find("Title: Add retry logic"))
		end)

		it("reports a warning for the file scope outside the diff view", function()
			kimchi_integration.setup(config.options.integrations.kimchi)
			fake_git({})

			local action
			for _, entry in ipairs(config.options.pulls.custom_actions) do
				if entry.id == "kimchi_ask_file" then
					action = entry
				end
			end
			local result
			action.run(PR, { repo_path = "/repo" }, function(ok, message)
				result = { ok = ok, message = message }
			end)

			assert.equals(1, #notifications.warn)
			assert.falsy(result.ok)
			assert.is_nil(kimchi_terminal.calls[1])
		end)

		it("reports an error when the merge base cannot be computed", function()
			kimchi_integration.setup(config.options.integrations.kimchi)
			fake_git({
				["-C /repo merge-base dstsha srcsha"] = { code = 128, stdout = "", stderr = "fatal: bad revision" },
			})

			local action
			for _, entry in ipairs(config.options.pulls.custom_actions) do
				if entry.id == "kimchi_ask_mr" then
					action = entry
				end
			end
			action.run(PR, { repo_path = "/repo" }, function() end)

			assert.equals(1, #notifications.error)
			assert.truthy(notifications.error[1]:find("merge base"))
			assert.is_nil(kimchi_terminal.calls[1])
		end)

		it("reports an error when no local repository exists", function()
			kimchi_integration.setup(config.options.integrations.kimchi)
			checkout.resolve_repo_path_for_pr = function(_, _, on_done)
				on_done(nil, "not found")
			end
			fake_git({})

			local action
			for _, entry in ipairs(config.options.pulls.custom_actions) do
				if entry.id == "kimchi_ask_mr" then
					action = entry
				end
			end
			action.run(PR, {}, function() end)

			assert.equals(1, #notifications.error)
			assert.truthy(notifications.error[1]:find("local repository"))
			assert.is_nil(kimchi_terminal.calls[1])
		end)

		it("reports an error when kimchi.nvim is not installed", function()
			kimchi_integration.setup(config.options.integrations.kimchi)
			remove_kimchi_stubs()
			fake_git({
				["-C /repo merge-base dstsha srcsha"] = { code = 0, stdout = "mergebase\n" },
				["-C /repo diff --numstat mergebase srcsha"] = { code = 0, stdout = NUMSTAT },
				["-C /repo diff mergebase srcsha"] = { code = 0, stdout = PATCH },
			})

			local action
			for _, entry in ipairs(config.options.pulls.custom_actions) do
				if entry.id == "kimchi_ask_mr" then
					action = entry
				end
			end
			local result
			action.run(PR, { repo_path = "/repo" }, function(ok, message)
				result = { ok = ok, message = message }
			end)

			assert.equals(1, #notifications.error)
			assert.truthy(notifications.error[1]:find("kimchi.nvim"))
			assert.falsy(result.ok)
		end)
	end)
end)
