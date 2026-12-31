local stub = require("luassert.stub")

local M = {}

local pending = {}

function M.install()
	pending = {}
	stub(vim.uv, "new_timer", function()
		local timer = {}
		function timer:start(ms, _, fn)
			pending[#pending + 1] = { ms = ms, fn = fn, timer = self }
		end
		function timer:stop() end
		function timer:close()
			self.closed = true
		end
		return timer
	end)
end

---@return { ms: integer }[]
function M.pending()
	return pending
end

function M.fire()
	local due = pending
	pending = {}
	for _, entry in ipairs(due) do
		if not entry.timer.closed then
			entry.fn()
		end
	end
	vim.wait(0, nil, 0)
end

return M
