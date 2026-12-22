local M = {}

---@param input string
---@return string[]
function M.split_tokens(input)
	local tokens, current = {}, {}
	local quoted = false
	for i = 1, #input do
		local char = input:sub(i, i)
		if char == '"' then
			quoted = not quoted
			table.insert(current, char)
		elseif char:match("%s") and not quoted then
			if #current > 0 then
				table.insert(tokens, table.concat(current))
				current = {}
			end
		else
			table.insert(current, char)
		end
	end
	if #current > 0 then
		table.insert(tokens, table.concat(current))
	end
	return tokens
end

---@param value string
---@return string
function M.url_encode(value)
	return (value:gsub("([^%w%-_.~])", function(char)
		return string.format("%%%02X", string.byte(char))
	end))
end

-- A commit hash needs a digit and a letter, so numbers and words like "deadbeef" are not taken for one.
---@param value string
---@return boolean
function M.looks_like_commit_hash(value)
	return #value >= 7
		and #value <= 40
		and value:match("^[%da-f]+$") ~= nil
		and value:find("%d") ~= nil
		and value:find("%l") ~= nil
end

---@param root string|nil
---@param path string
---@return string|nil
function M.relative_path(root, path)
	if not root then
		return
	end

	-- Linked dependencies may live outside the checkout.
	root = vim.uv.fs_realpath(root)
	local resolved_path = vim.uv.fs_realpath(path)
	if root and resolved_path and resolved_path:sub(1, #root + 1) == root .. "/" then
		return resolved_path:sub(#root + 2)
	end
end

return M
