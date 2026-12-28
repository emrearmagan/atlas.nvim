describe("core.logger", function()
	local logger, path

	before_each(function()
		package.loaded["atlas.core.logger"] = nil
		logger = require("atlas.core.logger")
		path = os.tmpname()
		logger.path = path
	end)

	after_each(function()
		os.remove(path)
	end)

	local function logged()
		local file = assert(io.open(path, "r"))
		local text = file:read("*a")
		file:close()
		return text
	end

	it("masks secrets in messages and fields", function()
		logger.logerror("Image download failed: https://user:pass@host.test/a.png?jwt=abc&size=2", {
			access_token = "gho_abc123",
			header = "PRIVATE-TOKEN: glpat-xyz",
			auth = "Bearer eyJhbGciOi",
			body = '{"access_token":"abc def"}',
			headers = '{ ["PRIVATE-TOKEN"] = "pat value", Authorization = "token pat" }',
			error = "bad credentials for ghp_secret and ATATT3xFf=",
			request = "Authorization: token 9f8e7d6c",
			provider = "github",
		})

		local text = logged()
		for _, secret in ipairs({ "pass", "abc", "gho_", "glpat", "eyJ", "ghp_", "ATATT", "pat", "9f8e7d6c" }) do
			assert.falsy(text:find(secret, 1, true), secret .. " leaked: " .. text)
		end
		assert.truthy(text:find("https://***@host.test/a.png?jwt=***&size=***", 1, true))
		assert.truthy(text:find("access_token=***", 1, true))
		assert.truthy(text:find("provider=github", 1, true))
	end)

	it("leaves normal text alone", function()
		logger.loginfo("OAuth token refresh", { host = "github.com", code = "401" })

		assert.truthy(logged():find("OAuth token refresh | code=401, host=github.com", 1, true))
	end)
end)
