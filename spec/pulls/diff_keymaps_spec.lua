local resolver = require("atlas.core.keymaps")
local help = require("atlas.ui.popups.help")
local diff_keymaps = require("atlas.pulls.diff.keymaps")

describe("pulls.diff.keymaps", function()
	local original_resolve, original_custom_items, original_register

	before_each(function()
		original_resolve = resolver.resolve
		original_custom_items = resolver.custom_items
		original_register = help.register

		resolver.resolve = function(action)
			return { key = { action }, desc = action }
		end
		resolver.custom_items = function()
			return {}
		end
		help.register = function() end
	end)

	after_each(function()
		resolver.resolve = original_resolve
		resolver.custom_items = original_custom_items
		help.register = original_register
	end)

	---@param supports_pending_reviews boolean
	---@param annotation_available boolean|nil
	---@return table<string, fun()>, table[]
	local function setup(supports_pending_reviews, annotation_available)
		local groups, calls = {}, {}
		local viewer = {
			session = {
				source = { kind = "pr" },
				provider = {
					capabilities = {
						reviews = {
							submit_review = supports_pending_reviews and function() end or nil,
						},
					},
				},
			},
			explorer = { buf = 1 },
			commits = { buf = 2 },
			renderer = {
				setup_keymaps = function(_, _, registered)
					groups = registered
				end,
			},
			run_annotation_action = function(_, action, pending)
				calls[#calls + 1] = { action = action, pending = pending }
				return annotation_available ~= false
			end,
			add_comment = function(_, pending)
				calls[#calls + 1] = { action = "new_comment", pending = pending }
			end,
		}

		diff_keymaps.setup(viewer)

		local callbacks = {}
		for _, group in ipairs(groups) do
			if group.name == "Comments" then
				for _, item in ipairs(group.items) do
					callbacks[item.key[1]] = item.callback
				end
			end
		end
		return callbacks, calls
	end

	it("replies with a pending review when the provider supports one", function()
		local callbacks, calls = setup(true)

		callbacks["ui.comments.reply"]()

		assert.same({ action = "add_comment", pending = true }, calls[1])
		assert.is_nil(calls[2])
	end)

	it("submits replies immediately when pending reviews are unsupported", function()
		local callbacks, calls = setup(false)

		callbacks["ui.comments.reply"]()

		assert.equal("add_comment", calls[1].action)
		assert.is_false(calls[1].pending)
	end)

	it("keeps pending line comments when no annotation is selected", function()
		local callbacks, calls = setup(true, false)

		callbacks["ui.comments.reply"]()

		assert.same({ action = "add_comment", pending = true }, calls[1])
		assert.same({ action = "new_comment", pending = true }, calls[2])
	end)

	it("edits the selected comment", function()
		local callbacks, calls = setup(false)

		callbacks["ui.comments.edit"]()

		assert.equal("edit_comment", calls[1].action)
		assert.is_nil(calls[1].pending)
	end)
end)
