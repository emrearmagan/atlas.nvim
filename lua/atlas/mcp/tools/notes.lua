local notes = require("atlas.pulls.notes")

local TARGET = {
	type = "string",
	minLength = 1,
	description = "Pull request URL, or an Atlas ref like github.com/owner/repo/pr-2. Use this or branch.",
}
local BRANCH = {
	type = "string",
	minLength = 1,
	description = "Branch name, for notes before there is a pull request. Use this or target.",
}
local REPOSITORY = {
	type = "string",
	minLength = 1,
	description = "Folder of the branch's repository. Defaults to the current directory.",
}
local ID = { type = "string", minLength = 1, description = "Note id from atlas_notes_list." }
local TYPE = { type = "string", enum = notes.types, description = "Defaults to note." }

---@param args { target: string|nil, branch: string|nil, repository: string|nil }
---@param context AtlasMcpContext
---@param on_done fun(target: AtlasStorageTarget|nil, err: string|nil)
local function target(args, context, on_done)
	notes.find_target({
		target = args.target,
		branch = args.branch,
		repository = args.repository,
		cwd = context.cwd,
	}, on_done)
end

---@param note_target AtlasStorageTarget
local function refresh(note_target)
	require("atlas.pulls.diff").refresh(note_target)
end

---@type AtlasMcpTool[]
return {
	{
		name = "atlas_notes_list",
		description = "List local Atlas review notes, optionally limited to one pull request or branch.",
		annotations = { readOnlyHint = true },
		inputSchema = { type = "object", properties = { target = TARGET, branch = BRANCH, repository = REPOSITORY } },
		call = function(args, context, on_done)
			if not args.target and not args.branch then
				on_done(notes.documents())
				return
			end
			target(args, context, function(note_target, err)
				if not note_target then
					on_done(nil, err)
					return
				end
				local items, list_err = notes.list(note_target)
				on_done(items and { target = note_target, notes = items }, list_err)
			end)
		end,
	},
	{
		name = "atlas_notes_add",
		description = "Add a private Atlas note to the diff of a pull request or branch.",
		inputSchema = {
			type = "object",
			properties = {
				target = TARGET,
				branch = BRANCH,
				repository = REPOSITORY,
				commit = {
					type = "string",
					minLength = 1,
					description = "Commit the note's lines refer to: the pull request head, or HEAD for a branch. For lines that are not committed yet, use the output of `git stash create`.",
				},
				file = { type = "string", minLength = 1, description = "Repository-relative file path." },
				start_line = {
					type = "integer",
					minimum = 1,
					description = "First line of the note, 1-based, in that commit. Omit for a file note.",
				},
				end_line = {
					type = "integer",
					minimum = 1,
					description = "Last line of a multi-line note. Defaults to start_line.",
				},
				body = { type = "string", minLength = 1, description = "Note text." },
				context = {
					type = "string",
					description = "Source lines of the note, separated by newlines. Shown with the note in Atlas. Needs start_line.",
				},
				type = TYPE,
			},
			required = { "commit", "file", "body" },
		},
		call = function(args, context, on_done)
			target(args, context, function(note_target, err)
				if not note_target then
					on_done(nil, err)
					return
				end
				local note, add_err = notes.add(note_target, {
					file_path = args.file,
					commit = args.commit,
					start_line = args.start_line,
					end_line = args.end_line or args.start_line,
					body = args.body,
					type = args.type,
					context = args.context and {
						start_line = args.start_line,
						lines = vim.split(args.context, "\n", { plain = true }),
					} or nil,
				})
				if note then
					refresh(note_target)
				end
				on_done(note, add_err)
			end)
		end,
	},
	{
		name = "atlas_notes_update",
		description = "Change the body, type, or resolved state of an Atlas note. Its file and lines cannot change.",
		inputSchema = {
			type = "object",
			properties = {
				target = TARGET,
				branch = BRANCH,
				repository = REPOSITORY,
				id = ID,
				body = { type = "string", minLength = 1, description = "New note text." },
				type = TYPE,
				resolved = { type = "boolean", description = "Mark the note resolved or open." },
			},
			required = { "id" },
		},
		call = function(args, context, on_done)
			if args.body == nil and args.type == nil and args.resolved == nil then
				on_done(nil, "Nothing to update: pass body, type, or resolved")
				return
			end
			target(args, context, function(note_target, err)
				if not note_target then
					on_done(nil, err)
					return
				end
				local note, update_err = notes.update(note_target, tostring(args.id), {
					body = args.body,
					type = args.type,
					resolved = args.resolved,
				})
				if note then
					refresh(note_target)
				end
				on_done(note, update_err)
			end)
		end,
	},
	{
		name = "atlas_notes_delete",
		description = "Delete an Atlas note.",
		inputSchema = {
			type = "object",
			properties = { target = TARGET, branch = BRANCH, repository = REPOSITORY, id = ID },
			required = { "id" },
		},
		call = function(args, context, on_done)
			target(args, context, function(note_target, err)
				if not note_target then
					on_done(nil, err)
					return
				end
				local id = tostring(args.id)
				local deleted, delete_err = notes.delete(note_target, id)
				if not deleted then
					on_done(nil, delete_err)
					return
				end
				refresh(note_target)
				on_done({ deleted = true, id = id })
			end)
		end,
	},
}
