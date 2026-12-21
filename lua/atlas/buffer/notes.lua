local git = require("atlas.core.git")
local notes = require("atlas.pulls.notes")
local request_scope = require("atlas.core.requests")

local M = {}

-- Remote repository of each Git root, false when it has none.
---@type table<string, AtlasTarget|false>
local repositories = {}

---@param root string
---@param on_done fun(repository: AtlasTarget|nil)
---@return { cancel: fun() }|nil
local function repository(root, on_done)
	if repositories[root] ~= nil then
		on_done(repositories[root] or nil)
		return nil
	end
	return git.local_repository(root, function(found)
		repositories[root] = found or false
		on_done(found)
	end)
end

-- The open notes of your branch on the file, where their lines are on disk now.
---@param root string
---@param file string Path relative to the root.
---@param on_done fun(items: AtlasDiffAnnotation[])
function M.load(root, file, on_done)
	local requests = request_scope.new()
	requests.run(function(done)
		return repository(root, done)
	end, function(found)
		if not found or not notes.has_branch_notes(found) then
			on_done({})
			return
		end

		requests.run(function(done)
			return git.current_branch(root, done)
		end, function(branch)
			local data = branch and notes.for_branch(found, branch)
			local items = vim.tbl_filter(function(note)
				return note.file_path == file and not note.resolved
			end, data and data.items or {})

			requests.run(function(done)
				return notes.locate(root, nil, items, done, file)
			end, function(positions)
				local annotations = {}
				for _, note in ipairs(items) do
					local position = positions[note.id]
					if not position.outdated then
						annotations[#annotations + 1] = {
							side = "RIGHT",
							start_line = position.start_line,
							end_line = position.end_line,
							note = note,
						}
					end
				end
				on_done(annotations)
			end)
		end)
	end)
end

return M
