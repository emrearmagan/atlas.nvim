local M = {}

local json = require("atlas.core.json")
local users = require("atlas.providers.linear.users")
local icons = require("atlas.ui.shared.icons")

-- Linear workflow state types mapped onto Atlas' shared status icons.
local STATE_ICONS = {
	triage = "info",
	backlog = "pending",
	unstarted = "pending",
	started = "progress",
	completed = "success",
	canceled = "stop",
	duplicate = "stop",
}

---@param raw any
---@return IssueRef|nil
local function parent_ref(raw)
	raw = json.safe_table(raw)
	local key = json.safe_str(raw.identifier)
	if key and key ~= "" then
		return { key = key, title = json.safe_str(raw.title) }
	end
end

---@param raw any
---@return LinearIssue|nil
function M.to_issue(raw)
	raw = json.safe_table(raw)
	local key = json.safe_str(raw.identifier)
	if not key or key == "" then
		return nil
	end
	local state = json.safe_table(raw.state)
	local state_type = json.safe_str(state.type)
	local icon, icon_hl = icons.get(STATE_ICONS[state_type] or "fallback")
	local team = json.safe_table(raw.team)
	local team_key = json.safe_str(team.key) or ""
	local team_name = json.safe_str(team.name) or ""
	local project = json.safe_table(raw.project)
	local project_name = json.safe_str(project.name)
	local cycle = json.safe_table(raw.cycle)
	local cycle_name = json.safe_str(cycle.name)
	local cycle_number = tonumber(json.nilify(cycle.number))
	local priority_value = tonumber(json.nilify(raw.priority))
	---@type LinearIssue
	local issue = {
		id = json.safe_str(raw.id),
		key = key,
		title = json.safe_str(raw.title) or "",
		icon = { icon = icon, hl_group = icon_hl },
		status = json.safe_str(state.name),
		status_id = state_type,
		-- 0 is "No priority": leave it empty so layouts show no priority icon.
		priority = priority_value ~= 0 and json.safe_str(raw.priorityLabel) or nil,
		priority_value = priority_value,
		team = (team_key ~= "" or team_name ~= "")
				and { id = json.safe_str(team.id), key = team_key, name = team_name }
			or nil,
		project = project_name and project_name ~= "" and { id = json.safe_str(project.id), name = project_name }
			or nil,
		cycle = cycle_number and {
			id = json.safe_str(cycle.id),
			name = cycle_name ~= "" and cycle_name or nil,
			number = cycle_number,
		} or nil,
		assignee = users.to_user(raw.assignee),
		reporter = users.to_user(raw.creator),
		story_points = tonumber(json.nilify(raw.estimate)),
		duedate = json.safe_str(raw.dueDate),
		parent = parent_ref(raw.parent),
		url = json.safe_str(raw.url),
		created_at = json.safe_str(raw.createdAt),
		updated_at = json.safe_str(raw.updatedAt),
		closed_at = json.safe_str(raw.completedAt) or json.safe_str(raw.canceledAt),
		comment_count = type(json.nilify(raw.comments)) == "table" and #json.safe_table(raw.comments.nodes) or nil,
	}
	return issue
end

---@param raw any
---@return LinearIssueDetails|nil
function M.to_issue_details(raw)
	if type(json.nilify(raw)) ~= "table" then
		return nil
	end
	local assignee = users.to_user(raw.assignee)
	local issue = M.to_issue(raw) or {}
	local labels = {}
	for _, label in ipairs(json.safe_table(json.safe_table(raw.labels).nodes)) do
		label = json.safe_table(label)
		local name = json.safe_str(label.name)
		if name and name ~= "" then
			table.insert(labels, { id = json.safe_str(label.id), name = name, color = json.safe_str(label.color) })
		end
	end
	local state = json.safe_table(raw.state)
	local milestone_name = json.safe_str(json.safe_table(raw.projectMilestone).name)
	local cycle = issue.cycle
	---@type LinearIssueDetails
	local details = {
		id = issue.id,
		key = issue.key,
		title = json.safe_str(raw.title),
		description = json.safe_str(raw.description) or "",
		team = issue.team,
		state = json.safe_str(state.id) and {
			id = state.id,
			name = json.safe_str(state.name) or "",
			type = json.safe_str(state.type) or "",
			color = json.safe_str(state.color) or "",
		} or nil,
		parent = issue.parent,
		story_points = issue.story_points,
		duedate = issue.duedate,
		priority_value = issue.priority_value,
		priority = issue.priority,
		project = issue.project,
		cycle = cycle,
		assignees = assignee and { assignee } or {},
		labels = labels,
		reactions = (M.to_reactions(raw.reactions)),
		milestone = milestone_name and { title = milestone_name } or cycle and {
			title = cycle.name or ("Cycle " .. cycle.number),
		} or nil,
	}
	return details
end

---@param raw any GraphQL `Comment`
---@param reporter AtlasUser|nil Issue creator, tagged as "Author" on their comments.
---@return LinearIssueComment|nil
function M.to_comment(raw, reporter)
	raw = json.safe_table(raw)
	local id = json.safe_str(raw.id)
	if not id or id == "" then
		return nil
	end
	local author = users.to_user(raw.user)
	if not author then
		-- Integrations (GitHub, Slack, ...) post as a bot actor without a user.
		local bot = json.safe_table(raw.botActor)
		local name = json.safe_str(bot.userDisplayName) or json.safe_str(bot.name)
		author = users.to_user({ id = json.safe_str(bot.id) or name, name = name })
	end
	-- Linear threads are one level deep: a reply's parent is the thread root.
	local parent_id = json.safe_str(json.safe_table(raw.parent).id)
	local reactions, reaction_ids = M.to_reactions(raw.reactions)
	return {
		id = id,
		url = json.safe_str(raw.url),
		author = author,
		author_roles = author and reporter and author.id == reporter.id and { "Author" } or nil,
		body = json.safe_str(raw.body) or "",
		created_at = json.safe_str(raw.createdAt) or "",
		parent_id = parent_id,
		thread_id = parent_id or id,
		reactions = reactions,
		reaction_ids = reaction_ids,
	}
end

---@param raw any GraphQL `Issue` with description, creator, createdAt and reactions.
---@return LinearIssueComment|nil
function M.to_description(raw)
	raw = json.safe_table(raw)
	local id = json.safe_str(raw.id)
	if not id or id == "" then
		return nil
	end
	local reactions, reaction_ids = M.to_reactions(raw.reactions)
	return {
		id = id,
		url = json.safe_str(raw.url),
		author = users.to_user(raw.creator),
		author_roles = { "Author" },
		body = json.safe_str(raw.description) or "",
		created_at = json.safe_str(raw.createdAt) or "",
		reactions = reactions,
		reaction_ids = reaction_ids,
	}
end

-- Linear stores these two under GitHub-style names; the rest already match atlas emoji names.
local EMOJI_NAMES = { ["+1"] = "thumbsup", ["-1"] = "thumbsdown" }

---Groups `reactions { id emoji user { ... isMe } }` by emoji, in the order they were first given.
---@param raw_list any
---@return AtlasReaction[] reactions
---@return table<string, string> reaction_ids The viewer's reaction id per Linear emoji, needed to remove it.
function M.to_reactions(raw_list)
	local reactions, by_emoji, reaction_ids = {}, {}, {}
	for _, raw in ipairs(json.safe_table(raw_list)) do
		raw = json.safe_table(raw)
		local emoji = json.safe_str(raw.emoji)
		if emoji and emoji ~= "" then
			local reaction = by_emoji[emoji]
			if not reaction then
				reaction = { name = EMOJI_NAMES[emoji] or emoji, count = 0, users = {}, reacted = false }
				by_emoji[emoji] = reaction
				table.insert(reactions, reaction)
			end
			reaction.count = reaction.count + 1
			local user = json.safe_table(raw.user)
			table.insert(reaction.users, users.to_user(user))
			if user.isMe == true then
				reaction.reacted = true
				reaction_ids[emoji] = json.safe_str(raw.id)
			end
		end
	end
	return reactions, reaction_ids
end

---@param raw_list any
---@return LinearIssue[]
function M.to_issues_list(raw_list)
	---@type LinearIssue[]
	local issues = {}
	for _, raw in ipairs(json.safe_table(raw_list)) do
		local issue = M.to_issue(raw)
		if issue then
			table.insert(issues, issue)
		end
	end
	return issues
end

---Workflow states keyed by type, the same key as Issue.status_id.
---@param raw_states any
---@return IssueStatus[]
function M.to_statuses(raw_states)
	local order = { triage = 1, backlog = 2, unstarted = 3, started = 4, completed = 5, canceled = 6, duplicate = 7 }
	local states = vim.tbl_filter(function(state)
		return type(state) == "table" and order[json.safe_str(state.type)] ~= nil
	end, json.safe_table(raw_states))
	table.sort(states, function(a, b)
		if a.type == b.type then
			return (tonumber(json.nilify(a.position)) or 0) < (tonumber(json.nilify(b.position)) or 0)
		end
		return order[a.type] < order[b.type]
	end)
	local statuses, seen = {}, {}
	for _, state in ipairs(states) do
		if not seen[state.type] then
			seen[state.type] = true
			table.insert(statuses, { id = state.type, name = json.safe_str(state.name) or state.type })
		end
	end
	return statuses
end

return M
