local mapper = require("atlas.providers.linear.mapper")

describe("Linear users", function()
	it("handles nullable names and absent users", function()
		assert.same(
			{ id = "user-1", name = "Jane Doe", username = "Jane Doe" },
			mapper.to_user({ id = "user-1", name = "Jane Doe", displayName = vim.NIL })
		)
		assert.same(
			{ id = "user-1", name = "jane", username = "jane" },
			mapper.to_user({ id = "user-1", name = vim.NIL, displayName = "jane" })
		)
		assert.is_nil(mapper.to_user(vim.NIL))
		assert.is_nil(mapper.to_user({ id = vim.NIL }))
	end)
end)
