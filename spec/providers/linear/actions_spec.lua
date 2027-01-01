local controller = require("atlas.issues.ui.dashboard.controller")
local issues_api = require("atlas.issues.providers.linear.api.issues")
local issues_state = require("atlas.issues.state")
local metadata = require("atlas.issues.providers.linear.api.metadata")
local notify = require("atlas.core.notify")
local picker = require("atlas.ui.picker")
local registry = require("atlas.issues.providers.linear.actions.registry")
local users = require("atlas.providers.linear.users")

describe("Linear quick actions", function()
	local updates, pick, picked_labels, view, input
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
		updates, pick, picked_labels, input = {}, nil, nil, nil
		view = { name = "Assigned", filter = { team = { key = { eq = "ROB" } } } }
		stub(notify, "loading")
		stub(notify, "clear")
		stub(notify, "success")
		stub(picker, "select", function(opts)
			pick = opts
		end)
		stub(picker, "multi_select", function(opts)
			picked_labels = opts
		end)
		stub(issues_state, "search_view", function()
			return view
		end)
		stub(vim.ui, "input", function(opts, on_confirm)
			input = { opts = opts, confirm = on_confirm }
		end)
		stub(users, "fetch_user", function(done)
			done({ id = "me", name = "Me" })
		end)
		stub(metadata, "list_transitions", function(team_id, done)
			assert.equal("team-uuid", team_id)
			done({
				{ id = "state-todo", name = "Todo", to_status_name = "Todo", icon = { icon = "o" } },
				{ id = "state-done", name = "Done", to_status_name = "Done", icon = { icon = "x" } },
			})
		end)
		stub(metadata, "list_members", function(_, done)
			done({
				{ id = "me", name = "Me" },
				{ id = "user-2", name = "Other" },
				{ id = "user-3", name = "Third" },
			})
		end)
		stub(metadata, "list_labels", function(_, done)
			done({ { id = "label-a", name = "Bug" }, { id = "label-b", name = "Feature" } })
		end)
		stub(issues_api, "update_issue", function(key, fields, done)
			table.insert(updates, { key = key, input = fields })
			done({ key = key })
		end)
		stub(issues_api, "fetch_issue", function(_, _, done)
			done({ labels = { { id = "label-a", name = "Bug" } }, is_subscribed = false })
		end)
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

	it("replaces the label set and skips unchanged selections", function()
		run("labels")
		assert.same({ { id = "label-a", name = "Bug" } }, picked_labels.selected)
		picked_labels.on_done(picked_labels.selected)
		assert.same({}, updates)
		picked_labels.on_done({ { id = "label-b" }, { id = "label-a" } })
		assert.same({ { key = "ROB-2", input = { labelIds = { "label-a", "label-b" } } } }, updates)
	end)

	it("toggles the subscription and updates loaded details", function()
		local subscriptions = {}
		stub(issues_api, "set_subscription", function(key, subscribe, done)
			table.insert(subscriptions, { key = key, subscribe = subscribe })
			done(subscribe)
		end)
		local details = { is_subscribed = true }
		local result = run("toggle_subscription", { details = details })
		assert.same({ { key = "ROB-2", subscribe = false } }, subscriptions)
		assert.is_false(details.is_subscribed)
		assert.is_nil(result())

		result = run("toggle_subscription")
		assert.same({ key = "ROB-2", subscribe = true }, subscriptions[2])
		assert.same({ issue_key = "ROB-2" }, result())
	end)

	it("warns when Linear keeps the assignee subscribed", function()
		local warn = stub(notify, "warn")
		stub(issues_api, "set_subscription", function(_, _, done)
			done(true)
		end)
		local details = { is_subscribed = true }
		run("toggle_subscription", { details = details })
		assert.is_true(details.is_subscribed)
		assert.stub(warn).was.called_with("Linear keeps the assignee subscribed to ROB-2")
	end)

	it("edits the search text and keeps the view's filter", function()
		local refresh = stub(controller, "refresh_view")
		run("edit_search")
		assert.equal("", input.opts.default)
		input.confirm("  login bug ")
		assert.equal("login bug", view.search)
		assert.same({ team = { key = { eq = "ROB" } } }, view.filter)
		assert.stub(refresh).was.called(1)
	end)
end)
