local M = {}

---@alias AtlasIconProvider fun(category: "file"|"directory", name: string): string|nil, string|nil

---@type AtlasIconProvider|false|nil
local icon_provider

---@class AtlasIconStyle
---@field icon string
---@field hl_group string|nil

---@type table<string, AtlasIconStyle>
local ICONS = {
	fallback = { icon = "", hl_group = "AtlasTextMuted" },

	overview = { icon = "", hl_group = "AtlasTextMuted" },
	search = { icon = "", hl_group = "AtlasTextMuted" },
	link = { icon = "", hl_group = "AtlasTextMuted" },

	folder_closed = { icon = "", hl_group = "AtlasLogInfo" },
	folder_open = { icon = "", hl_group = "AtlasLogInfo" },
	file = { icon = "", hl_group = "AtlasTextMuted" },
	fold_closed = { icon = "", hl_group = "AtlasTextMuted" },
	fold_open = { icon = "", hl_group = "AtlasTextMuted" },
	arrow_right = { icon = "", hl_group = "AtlasTextMuted" },

	repo = { icon = "", hl_group = "AtlasTextMuted" },
	branch = { icon = "", hl_group = "AtlasTextMuted" },
	fork = { icon = "", hl_group = "AtlasLogInfo" },
	commit = { icon = "", hl_group = "AtlasTextMuted" },
	tag = { icon = "", hl_group = "AtlasTextMuted" },
	changes = { icon = "󱓉", hl_group = "AtlasTextMuted" },
	pipeline = { icon = "󰜎", hl_group = "AtlasTextMuted" },

	pr = { icon = "", hl_group = "AtlasTextPositive" },
	draft_pr = { icon = "", hl_group = "AtlasPRDraft" },
	merged_pr = { icon = "", hl_group = "AtlasPRMerged" },
	declined_pr = { icon = "", hl_group = "AtlasPRDeclined" },
	stack = { icon = "󰌨", hl_group = "AtlasTextMuted" },
	lsp = { icon = "", hl_group = "AtlasTextMuted" },
	issue = { icon = "", hl_group = "AtlasTextPositive" },
	tasks = { icon = "󰘽", hl_group = "AtlasTextWarning" },

	user = { icon = "", hl_group = "AtlasTextMuted" },
	comment = { icon = "", hl_group = "AtlasTextMuted" },
	upvote = { icon = "", hl_group = "AtlasTextMuted" },
	conversation = { icon = "", hl_group = "AtlasTextMuted" },
	review = { icon = "", hl_group = "AtlasTextMuted" },

	activity = { icon = "󱐋", hl_group = "AtlasTextMuted" },
	activity_more = { icon = "󰉺", hl_group = "AtlasTextMuted" },
	created = { icon = "󰃭", hl_group = "AtlasTextMuted" },
	updated = { icon = "󰥔", hl_group = "AtlasTextMuted" },

	edit = { icon = "", hl_group = "AtlasTextMuted" },
	delete = { icon = "󰆴", hl_group = "AtlasLogError" },
	run = { icon = "", hl_group = "AtlasTextWarning" },
	stop = { icon = "󰓛", hl_group = "AtlasTextMuted" },

	pending = { icon = "○", hl_group = "AtlasTextMuted" },
	progress = { icon = "󰦖", hl_group = "AtlasTextWarning" },
	success = { icon = "", hl_group = "AtlasTextPositive" },
	check_circle = { icon = "", hl_group = "AtlasTextPositive" },
	info = { icon = "", hl_group = "AtlasTextMuted" },
	warning = { icon = "", hl_group = "AtlasTextMuted" },
	error = { icon = "", hl_group = "AtlasLogError" },

	checkbox_unchecked = { icon = "", hl_group = "AtlasTextMuted" },
	checkbox_checked = { icon = "", hl_group = "AtlasTextPositive" },

	bell = { icon = "󰂚", hl_group = "AtlasTextMuted" },
	bell_no = { icon = "󰂛", hl_group = "AtlasTextMuted" },
	bell_unread = { icon = "󱅫", hl_group = "AtlasLogInfo" },
	watching = { icon = "", hl_group = "AtlasTextPositive" },

	pin = { icon = "󰐃", hl_group = "AtlasTextNote" },
	star = { icon = "󰓎", hl_group = "AtlasTextWarning" },
	dot = { icon = "●", hl_group = "AtlasTextMuted" },
}

---@type table<string, table<string, AtlasIconStyle>>
local SECTIONS = {
	priority = {
		urgent = { icon = "", hl_group = "AtlasLogError" },
		highest = { icon = "", hl_group = "AtlasLogError" },
		blocker = { icon = "", hl_group = "AtlasLogError" },
		high = { icon = "", hl_group = "AtlasLogError" },
		medium = { icon = "", hl_group = "AtlasTextWarning" },
		low = { icon = "", hl_group = "AtlasTextPositive" },
		lowest = { icon = "", hl_group = "AtlasTextPositive" },
	},
	status = {
		successful = ICONS.success,
		failed = ICONS.error,
		inprogress = ICONS.progress,
		pending = ICONS.pending,
		queued = ICONS.updated,
		paused = { icon = "", hl_group = "AtlasTextWarning" },
		warning = { icon = "", hl_group = "AtlasTextWarning" },
		canceled = ICONS.stop,
		skipped = ICONS.arrow_right,
		manual = ICONS.run,
		stopped = ICONS.stop,
	},
	log = {
		error = ICONS.error,
		warn = ICONS.warning,
		info = ICONS.info,
		debug = ICONS.info,
		success = ICONS.success,
		canceled = ICONS.stop,
		skipped = ICONS.arrow_right,
	},
	picker = {
		prompt = { icon = "›", hl_group = "AtlasTextNote" },
		selected = ICONS.success,
		unselected = ICONS.pending,
	},
	actions = {
		success = ICONS.success,
		changes = ICONS.changes,
		merge = ICONS.merged_pr,
		auto_merge = { icon = "", hl_group = "AtlasTextPositive" },
		edit = ICONS.edit,
		close = ICONS.error,
		reopen = { icon = "", hl_group = "AtlasTextMuted" },
		review = ICONS.review,
		user = ICONS.user,
		label = ICONS.tag,
		issue_type = { icon = ICONS.issue.icon, hl_group = "AtlasTextMuted" },
		create = ICONS.issue,
		search = ICONS.search,
		notification = ICONS.bell,
		pipeline = ICONS.pipeline,
		checkout = ICONS.branch,
		open_in_browser = { icon = "󰖟", hl_group = "AtlasTextMuted" },
		transition = { icon = "", hl_group = "AtlasTextMuted" },
		delete = ICONS.delete,
		run = ICONS.run,
		stop = ICONS.stop,
		retry = { icon = "󰑐", hl_group = "AtlasTextMuted" },
		details = ICONS.overview,
		save = { icon = "", hl_group = "AtlasTextMuted" },
		custom = { icon = "", hl_group = "AtlasTextMuted" },
	},
}

---@param name string
---@param section? "priority"|"status"|"log"|"picker"|"actions"
---@return string, string
function M.get(name, section)
	local style = (section and SECTIONS[section] or ICONS)[name:lower()] or ICONS.fallback
	return style.icon, style.hl_group
end

---@return AtlasIconProvider|false
local function resolve_icon_provider()
	-- selene: allow(global_usage)
	local mini_icons = _G.MiniIcons
	if mini_icons then
		return function(category, name)
			return mini_icons.get(category, name)
		end
	end

	local has_devicons, devicons = pcall(require, "nvim-web-devicons")
	if has_devicons then
		return function(category, name)
			if category == "file" then
				return devicons.get_icon(name, nil, { default = true })
			end
		end
	end

	return false
end

---@param category "file"|"directory"
---@param name string
---@return string|nil, string|nil
local function provider_icon(category, name)
	if icon_provider == nil then
		icon_provider = resolve_icon_provider()
	end
	if icon_provider then
		return icon_provider(category, name)
	end
end

---@param name string File name
---@return string icon, string|nil hl_group
function M.file(name)
	local icon, hl_group = provider_icon("file", name)
	if icon then
		return icon, hl_group
	end
	return M.get("file")
end

---@param name string Directory name
---@param collapsed boolean|nil
---@return string icon, string|nil hl_group
function M.directory(name, collapsed)
	local icon, hl_group = provider_icon("directory", name)
	if icon then
		return icon, hl_group
	end
	return M.get(collapsed and "folder_closed" or "folder_open")
end

---@param provider_id AtlasProviderId
---@param domain AtlasDomain
---@return string, string
function M.provider_icon(provider_id, domain)
	local provider_domain = require("atlas.providers").domain(provider_id, domain)
	local style = provider_domain and provider_domain.icon or ICONS.fallback
	return style.icon, style.hl_group
end

return M
