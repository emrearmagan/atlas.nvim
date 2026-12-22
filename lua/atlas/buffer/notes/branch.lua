local context = require("atlas.buffer.context")
local git = require("atlas.core.git")
local notes = require("atlas.pulls.notes")
local notify = require("atlas.core.notify")
local request_scope = require("atlas.core.requests")

local M = {}

---@param root string
---@param on_done fun(data: { target: AtlasStorageTarget, items: AtlasNote[] }|nil, err: string|nil)
---@return { cancel: fun() }
local function branch_notes(root, on_done)
	local requests = request_scope.new()
	requests.run(function(done)
		return context.repository(root, done)
	end, function(found)
		if not found then
			on_done(nil, "No supported Git repository found")
			return
		end

		requests.run(function(done)
			return git.current_branch(root, done)
		end, function(branch)
			if not branch then
				on_done(nil, "Notes need a branch, HEAD is detached")
				return
			end
			on_done(notes.for_branch(found, branch))
		end)
	end)
	return { cancel = requests.cancel }
end

---@param file { root: string, path: string }
---@param on_done fun(items: AtlasDiffAnnotation[], target: AtlasStorageTarget|nil)
function M.load(file, on_done)
	local requests = request_scope.new()
	requests.run(function(done)
		return context.repository(file.root, done)
	end, function(found)
		if not found or not notes.has_branch_notes(found) then
			on_done({})
			return
		end

		requests.run(function(done)
			return branch_notes(file.root, done)
		end, function(data)
			local items = vim.tbl_filter(function(note)
				return note.file_path == file.path and not note.resolved
			end, data and data.items or {})

			requests.run(function(done)
				return notes.locate(file.root, nil, items, done, file.path)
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
				on_done(annotations, data and data.target)
			end)
		end)
	end)
end

---@param file { root: string, path: string }
---@param lines string[]
---@param first integer
---@param last integer
---@param on_added fun()
function M.add(file, lines, first, last, on_added)
	local context_start = math.max(1, first - 2)

	request_scope.new().all({
		notes = function(done)
			return branch_notes(file.root, done)
		end,
		commit = function(done)
			return git.snapshot(file.root, done)
		end,
	}, function(values, errors)
		local data = values.notes
		if not data then
			notify.warn(errors.notes, { vim_notify = true })
			return
		end
		if not values.commit then
			notify.error(errors.commit or "Unable to read the commit", { vim_notify = true })
			return
		end

		require("atlas.pulls.notes.ui.editor").create(data.target, {
			file_path = file.path,
			commit = values.commit,
			start_line = first,
			end_line = last,
			body = "",
			context = {
				start_line = context_start,
				lines = vim.list_slice(lines, context_start, math.min(#lines, last + 2)),
			},
		}, function(note, err)
			if not note then
				notify.error(err, { vim_notify = true })
				return
			end
			notify.success("Note added", { timeout = 1200 })
			on_added()
		end)
	end)
end

return M
