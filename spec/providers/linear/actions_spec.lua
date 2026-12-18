local registry_name = "atlas.issues.providers.linear.actions.registry"
local api_name = "atlas.issues.providers.linear.api.issues"
local metadata_name = "atlas.issues.providers.linear.api.metadata"
local users_name = "atlas.providers.linear.users"
local state_name = "atlas.issues.state"
local controller_name = "atlas.issues.ui.dashboard.controller"
local notify_name = "atlas.core.notify"
local picker_name = "atlas.ui.picker"
local module_names =
	{ registry_name, api_name, metadata_name, users_name, state_name, controller_name, notify_name, picker_name }

describe("Linear quick actions", function()
	local original = {}
	local original_input
	local registry, updates, subscriptions, pick, picked_labels, refreshed, view, input
	local issue = {
		key = "ROB-2",
		title = "Test",
		status = "Todo",
		priority_value = 3,
		assignee = { id = "user-2", name = "Other" },
		team = { id = "team-uuid", key = "ROB", name = "Robson" },
	}

	local function action(id)
		for _, item in ipairs(registry) do
			if item.id == id then
				return item
			end
		end
		error("missing action " .. id)
	end

	local function run(id, context)
		local result, failure
		action(id).run(vim.tbl_extend("force", { issue = issue }, context or {}), function(value, err)
			result, failure = value, err
		end)
		return function()
			return result, failure
		end
	end

	before_each(function()
		for _, name in ipairs(module_names) do
			original[name] = package.loaded[name]
			package.loaded[name] = nil
		end
		original_input = vim.ui and vim.ui.input
		vim.ui = vim.ui or {}
		updates, subscriptions, pick, picked_labels, refreshed, input = {}, {}, nil, nil, false, nil
		view = { name = "Assigned", filter = { team = { key = { eq = "ROB" } } } }
		package.loaded[notify_name] = setmetatable({}, {
			__index = function()
				return function() end
			end,
		})
		package.loaded[picker_name] = {
			select = function(opts)
				pick = opts
			end,
			multi_select = function(opts)
				picked_labels = opts
			end,
		}
		package.loaded[state_name] = {
			search_view = function()
				return view
			end,
		}
		package.loaded[controller_name] = {
			refresh_view = function()
				refreshed = true
			end,
		}
		vim.ui.input = function(opts, on_confirm)
			input = { opts = opts, confirm = on_confirm }
		end
		package.loaded[users_name] = {
			fetch_user = function(done)
				done({ id = "me", name = "Me" })
			end,
		}
		package.loaded[metadata_name] = {
			list_transitions = function(team_id, done)
				assert.equal("team-uuid", team_id)
				done({
					{ id = "state-todo", name = "Todo", to_status_name = "Todo", icon = { icon = "o" } },
					{ id = "state-done", name = "Done", to_status_name = "Done", icon = { icon = "x" } },
				})
			end,
			list_members = function(_, done)
				done({
					{ id = "me", name = "Me" },
					{ id = "user-2", name = "Other" },
					{ id = "user-3", name = "Third" },
				})
			end,
			list_labels = function(_, done)
				done({ { id = "label-a", name = "Bug" }, { id = "label-b", name = "Feature" } })
			end,
		}
		package.loaded[api_name] = {
			update_issue = function(key, fields, done)
				table.insert(updates, { key = key, input = fields })
				done({ key = key })
			end,
			set_subscription = function(key, subscribe, done)
				table.insert(subscriptions, { key = key, subscribe = subscribe })
				done(subscribe)
			end,
			fetch_issue = function(_, _, done)
				done({ labels = { { id = "label-a", name = "Bug" } }, is_subscribed = false })
			end,
		}
		registry = require(registry_name)
	end)

	after_each(function()
		vim.ui.input = original_input
		for _, name in ipairs(module_names) do
			package.loaded[name] = original[name]
		end
	end)

	it("transitions to a workflow state other than the current one", function()
		local result = run("transition")
		assert.same(
			{ "Done" },
			vim.tbl_map(function(item)
				return item.name
			end, pick.items)
		)
		pick.on_select(pick.items[1])
		assert.same({ { key = "ROB-2", input = { stateId = "state-done" } } }, updates)
		assert.same({ issue_key = "ROB-2" }, result())
	end)

	it("offers me first, other members, and unassign without the current assignee", function()
		local result = run("assign")
		assert.same(
			{ "Assign to me (Me)", "Third", "Unassign" },
			vim.tbl_map(function(item)
				return item.label
			end, pick.items)
		)
		pick.on_select(pick.items[1])
		pick.on_select(pick.items[3])
		assert.same({
			{ key = "ROB-2", input = { assigneeId = "me" } },
			{ key = "ROB-2", input = { assigneeId = vim.NIL } },
		}, updates)
		assert.same({ issue_key = "ROB-2" }, result())
	end)

	it("does nothing when the picker is cancelled", function()
		local result = run("transition")
		pick.on_select(nil)
		assert.same({}, updates)
		assert.is_nil(result())
	end)

	it("replaces the label set and skips unchanged selections", function()
		run("labels")
		assert.same({ { id = "label-a", name = "Bug" } }, picked_labels.selected)
		picked_labels.on_done(picked_labels.selected)
		assert.same({}, updates)
		picked_labels.on_done({ { id = "label-b" }, { id = "label-a" } })
		assert.same({ { key = "ROB-2", input = { labelIds = { "label-a", "label-b" } } } }, updates)
	end)

	it("changes the priority", function()
		run("priority")
		assert.is_nil(vim.tbl_filter(function(item)
			return item.value == 3
		end, pick.items)[1])
		pick.on_select(pick.items[1])
		assert.same({ { key = "ROB-2", input = { priority = 0 } } }, updates)
	end)

	it("toggles the subscription and updates loaded details", function()
		local details = { is_subscribed = true }
		local result = run("toggle_subscription", { details = details })
		assert.same({ { key = "ROB-2", subscribe = false } }, subscriptions)
		assert.is_false(details.is_subscribed)
		assert.is_nil(result())

		result = run("toggle_subscription")
		assert.same({ key = "ROB-2", subscribe = true }, subscriptions[2])
		assert.same({ issue_key = "ROB-2" }, result())

		local warned
		package.loaded[notify_name].warn = function(message)
			warned = message
		end
		package.loaded[api_name].set_subscription = function(_, _, done)
			done(true)
		end
		details.is_subscribed = true
		run("toggle_subscription", { details = details })
		assert.is_true(details.is_subscribed)
		assert.equal("Linear keeps the assignee subscribed to ROB-2", warned)
	end)

	it("edits the search term or the whole query of the current view", function()
		run("edit_search")
		assert.equal('{"filter":{"team":{"key":{"eq":"ROB"}}}}', input.opts.default)
		input.confirm("login bug")
		assert.equal("login bug", view.search)
		assert.same({ team = { key = { eq = "ROB" } } }, view.filter)
		assert.is_true(refreshed)

		-- The busted vim stub has no JSON decoder.
		local decode = vim.json.decode
		vim.json.decode = function(text)
			assert.equal('{"search":"crash","order_by":"createdAt"}', text)
			return { search = "crash", order_by = "createdAt" }
		end
		run("edit_search")
		input.confirm('{"search":"crash","order_by":"createdAt"}')
		vim.json.decode = decode
		assert.same({ "crash", "createdAt" }, { view.search, view.order_by })
		assert.is_nil(view.filter)

		refreshed = false
		run("edit_search")
		input.confirm("{not json")
		assert.is_false(refreshed)
	end)
end)
