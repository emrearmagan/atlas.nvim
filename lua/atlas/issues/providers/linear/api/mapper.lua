local M = {}

local json = require("atlas.core.json")
local linear_mapper = require("atlas.providers.linear.mapper")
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

local STATE_ORDER = { triage = 1, backlog = 2, unstarted = 3, started = 4, completed = 5, canceled = 6, duplicate = 7 }

---@type { value: integer, label: string }[]
M.priorities = {
	{ value = 0, label = "No priority" },
	{ value = 1, label = "Urgent" },
	{ value = 2, label = "High" },
	{ value = 3, label = "Medium" },
	{ value = 4, label = "Low" },
}

---@type AtlasReactionOption[]
M.reactions = {
	{ name = "thumbsup", key = "+1" },
	{ name = "thumbsdown", key = "-1" },
	{ name = "heart" },
	{ name = "tada" },
	{ name = "laughing" },
	{ name = "eyes" },
	{ name = "rocket" },
	{ name = "confused" },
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

---@param user any GraphQL `User`
---@param bot any GraphQL `ActorBot`
---@return AtlasUser|nil
local function user_or_bot(user, bot)
	local author = linear_mapper.to_user(user)
	if not author then
		-- Integrations (GitHub, Slack, ...) act as a bot actor without a user.
		bot = json.safe_table(bot)
		local name = json.safe_str(bot.userDisplayName) or json.safe_str(bot.name)
		author = linear_mapper.to_user({ id = json.safe_str(bot.id) or name, name = name })
	end
	return author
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
		assignee = linear_mapper.to_user(raw.assignee),
		reporter = linear_mapper.to_user(raw.creator),
		story_points = tonumber(json.nilify(raw.estimate)),
		duedate = json.safe_str(raw.dueDate),
		parent = parent_ref(raw.parent),
		url = json.safe_str(raw.url),
		created_at = json.safe_str(raw.createdAt),
		updated_at = json.safe_str(raw.updatedAt),
		closed_at = json.safe_str(raw.completedAt) or json.safe_str(raw.canceledAt),
	}
	return issue
end

---@param raw any
---@return LinearIssueDetails|nil
function M.to_issue_details(raw)
	local issue = M.to_issue(raw)
	if not issue then
		return nil
	end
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
		assignees = issue.assignee and { issue.assignee } or {},
		labels = labels,
		reactions = (M.to_reactions(raw.reactions)),
		-- The query only selects the viewer among the subscribers.
		is_subscribed = #json.safe_table(json.safe_table(raw.subscribers).nodes) > 0,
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
	local author = user_or_bot(raw.user, raw.botActor)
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
		author = linear_mapper.to_user(raw.creator),
		author_roles = { "Author" },
		body = json.safe_str(raw.description) or "",
		created_at = json.safe_str(raw.createdAt) or "",
		reactions = reactions,
		reaction_ids = reaction_ids,
	}
end

---@param emoji string
---@return string
local function reaction_name(emoji)
	for _, option in ipairs(M.reactions) do
		if (option.key or option.name) == emoji then
			return option.name
		end
	end
	return emoji
end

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
				reaction = { name = reaction_name(emoji), count = 0, users = {}, reacted = false }
				by_emoji[emoji] = reaction
				table.insert(reactions, reaction)
			end
			reaction.count = reaction.count + 1
			local user = json.safe_table(raw.user)
			table.insert(reaction.users, linear_mapper.to_user(user))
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

local CLOSED_STATES = { completed = true, canceled = true, duplicate = true }

---@param value number|nil
---@return string|nil
local function priority_label(value)
	local priority = value and M.priorities[value + 1]
	return priority and priority.label
end

---@param from any
---@param to any
---@return string
local function change(from, to)
	return string.format("%s -> %s", from or "None", to or "None")
end

---@param raw any GraphQL `IssueLabel` list
---@return string
local function label_names(raw)
	local names = {}
	for _, label in ipairs(json.safe_table(raw)) do
		table.insert(names, json.safe_str(json.safe_table(label).name))
	end
	return table.concat(names, ", ")
end

---@param raw any GraphQL `Cycle`
---@return string|nil
local function cycle_name(raw)
	raw = json.safe_table(raw)
	local number = tonumber(json.nilify(raw.number))
	return json.safe_str(raw.name) or (number and ("Cycle " .. number))
end

---One IssueHistory node holds every field changed in one update, so it can give several entries.
---@param raw any GraphQL `IssueHistory`
---@return IssueActivityEntry[]
function M.to_history_entries(raw)
	raw = json.safe_table(raw)
	local actor = user_or_bot(raw.actor, raw.botActor)
	-- Linear merges an actor's quick successive changes into one node and bumps updatedAt.
	local date = json.safe_str(raw.updatedAt) or json.safe_str(raw.createdAt)
	local entries = {}
	local function add(kind, label, body)
		table.insert(entries, { kind = kind, actor = actor, date = date, label = label, body = body })
	end
	local function named(field)
		local value = json.safe_table(raw[field])
		return json.safe_str(value.name) or json.safe_str(value.identifier)
	end

	local from_state, to_state = json.safe_table(raw.fromState), json.safe_table(raw.toState)
	if json.safe_str(to_state.id) or json.safe_str(to_state.name) then
		local body = change(json.safe_str(from_state.name), json.safe_str(to_state.name))
		local from_type, to_type = json.safe_str(from_state.type), json.safe_str(to_state.type)
		if CLOSED_STATES[to_type] and not CLOSED_STATES[from_type] then
			add("closed", "closed", body)
		elseif CLOSED_STATES[from_type] and not CLOSED_STATES[to_type] then
			add("reopened", "reopened", body)
		else
			add("other", "changed status", body)
		end
	end
	if json.safe_str(raw.fromTitle) then
		add("renamed", "renamed", change(raw.fromTitle, json.safe_str(raw.toTitle)))
	end
	local to_assignee, from_assignee = named("toAssignee"), named("fromAssignee")
	if to_assignee then
		add("assigned", "assigned " .. to_assignee)
	elseif from_assignee then
		add("unassigned", "unassigned " .. from_assignee)
	end
	local added, removed = label_names(raw.addedLabels), label_names(raw.removedLabels)
	if added ~= "" then
		add("labeled", "added label: " .. added)
	end
	if removed ~= "" then
		add("unlabeled", "removed label: " .. removed)
	end
	local milestones = {
		{ "milestone", named("fromProjectMilestone"), named("toProjectMilestone") },
		{ "cycle", cycle_name(raw.fromCycle), cycle_name(raw.toCycle) },
	}
	for _, field in ipairs(milestones) do
		if field[3] then
			add("milestoned", "added " .. field[1] .. ": " .. field[3])
		elseif field[2] then
			add("demilestoned", "removed " .. field[1] .. ": " .. field[2])
		end
	end
	local from_priority, to_priority = tonumber(json.nilify(raw.fromPriority)), tonumber(json.nilify(raw.toPriority))
	if (from_priority or to_priority) and from_priority ~= to_priority then
		add("other", "changed priority", change(priority_label(from_priority), priority_label(to_priority)))
	end
	local from_estimate, to_estimate = tonumber(json.nilify(raw.fromEstimate)), tonumber(json.nilify(raw.toEstimate))
	if (from_estimate or to_estimate) and from_estimate ~= to_estimate then
		add("other", "changed estimate", change(from_estimate, to_estimate))
	end
	for _, field in ipairs({ { "Project", "project" }, { "Parent", "parent" } }) do
		local from, to = named("from" .. field[1]), named("to" .. field[1])
		if from or to then
			add("other", "changed " .. field[2], change(from, to))
		end
	end
	local from_due, to_due = json.safe_str(raw.fromDueDate), json.safe_str(raw.toDueDate)
	if from_due or to_due then
		add("other", "changed due date", change(from_due, to_due))
	end
	return entries
end

---@param nodes any GraphQL `IssueHistory` list, newest first as Linear returns it
---@return IssueActivityEntry[] entries Oldest first
function M.to_history(nodes)
	local entries = {}
	nodes = json.safe_table(nodes)
	for i = #nodes, 1, -1 do
		vim.list_extend(entries, M.to_history_entries(nodes[i]))
	end
	return entries
end

---Sorts workflow states by type in Linear's order, then by position.
---@generic T: table
---@param states T[]
---@return T[]
function M.sort_states(states)
	table.sort(states, function(a, b)
		if a.type == b.type then
			return (tonumber(json.nilify(a.position)) or 0) < (tonumber(json.nilify(b.position)) or 0)
		end
		-- A state type Linear adds later sorts last instead of breaking the sort.
		return (STATE_ORDER[a.type] or 99) < (STATE_ORDER[b.type] or 99)
	end)
	return states
end

---Workflow states keyed by type, the same key as Issue.status_id.
---@param raw_states any
---@return IssueStatus[]
function M.to_statuses(raw_states)
	local states = vim.tbl_filter(function(state)
		return type(state) == "table" and STATE_ORDER[json.safe_str(state.type)] ~= nil
	end, json.safe_table(raw_states))
	local statuses, seen = {}, {}
	for _, state in ipairs(M.sort_states(states)) do
		if not seen[state.type] then
			seen[state.type] = true
			table.insert(statuses, { id = state.type, name = json.safe_str(state.name) or state.type })
		end
	end
	return statuses
end

---@param states LinearState[]
---@return IssueTransition[]
function M.to_transitions(states)
	return vim.tbl_map(function(state)
		local icon, hl_group = icons.get(STATE_ICONS[state.type] or "fallback")
		return {
			id = state.id,
			name = state.name,
			icon = { icon = icon, hl_group = hl_group },
			to_status_name = state.name,
		}
	end, states)
end

return M
