local M = {}

local pending, saved = {}, nil

function M.install()
	pending, saved = {}, vim.uv
	vim.uv = setmetatable({
		new_timer = function()
			local timer = {}
			function timer:start(ms, _, fn)
				pending[#pending + 1] = { ms = ms, fn = fn, timer = self }
			end
			function timer:stop() end
			function timer:close()
				self.closed = true
			end
			return timer
		end,
	}, { __index = saved })
end

function M.restore()
	vim.uv = saved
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
end

return M
