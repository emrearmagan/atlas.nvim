-- Keymaps

---@alias AtlasKeymapValue string|string[]|false|nil

-- Pulls Provider Config

---@alias AtlasGitTransport "https"|"ssh"
---@alias AtlasPullsViewLayout "compact"|"grouped"|"plain"
---@alias AtlasIssuesViewLayout "compact"|"plain"|"board"
---@alias AtlasMergeMethod "merge"|"squash"

---@class AtlasPullsViewConfig
---@field name string
---@field key string|nil
---@field layout AtlasPullsViewLayout|nil
---@field current_repo boolean|nil
---@field search string|nil
---@field _states PullsStateFilter[]|nil

---@class AtlasIssuesViewConfig
---@field name string
---@field key string|nil
---@field layout AtlasIssuesViewLayout|nil
---@field search string|nil

---@class AtlasListColumn
---@field key string
---@field name string Header text or icon.
---@field value fun(item: PullRequest|Issue): string, string|nil Cell text and highlight group.

---@class AtlasPullsRepoConfig
---@field settings table<string, AtlasPullsRepoSettings>|nil
---@field paths table<string, string>|nil

---@class AtlasPullsRepoSettings
---@field readme string|nil
---@field pr_template string|nil
---@field merge_method AtlasMergeMethod|nil
---@field delete_source_branch boolean|nil

---@class AtlasPullsDescriptionConfig
---@field include_summary boolean|nil
---@field include_commit_hashes boolean|nil
---@field include_related boolean|nil
---@field include_diffstat boolean|nil
---@field generate fun(pr: PullsCreateDescription, done: fun())|nil

---@class AtlasPullsDiffExplorerConfig
---@field grouped boolean|nil
---@field hidden boolean|nil
---@field commits AtlasPullsDiffCommitsConfig|nil
---@field width integer|nil
---@field initial_focus "explorer"|"diff"|nil
---@field preview boolean|nil
---@field focus_on_select boolean|nil
---@field ignore string[]|nil

---@alias AtlasDiffSourceKind "pr"|"refs"|"worktree"

---@class AtlasPullsDiffCommitsConfig
---@field hidden boolean|AtlasDiffSourceKind|AtlasDiffSourceKind[]|nil Source names hide it only for those kinds of diff.
---@field height integer|nil Percent of the explorer column.

---@class AtlasPullsDiffReviewPanelConfig
---@field hidden boolean|nil
---@field height integer|nil

---@alias AtlasPullsDiffOpenCommand "auto"|"AtlasDiff"|"DiffviewOpen"|"CodeDiff"

-- Backs the diff with a `pulls.worktree` so language servers attach to the new side.
---@class AtlasPullsDiffLspConfig
---@field enabled boolean|nil

---@class AtlasPullsWorktreeConfig
---@field dir string|(fun(ctx: AtlasWorktreeContext): string|nil)|nil
---@field link string[]|nil
---@field on_create (fun(ctx: AtlasWorktreeContext, done: fun(result?: vim.SystemCompleted), write: fun(text: string)))|nil
---@field create (fun(ctx: AtlasWorktreeContext, done: fun(path: string|nil, err: string|nil)))|nil Requires `remove`.
---@field remove (fun(ctx: AtlasWorktreeContext, done: fun(result?: vim.SystemCompleted)))|nil Requires `create`.

---@class AtlasPullsDiffSignsConfig
---@field comment string|nil
---@field changed string|nil
---@field outdated string|nil
---@field added string|nil
---@field modified string|nil
---@field deleted string|nil
---@field renamed string|nil
---@field copied string|nil
---@field type_changed string|nil
---@field conflicted string|nil

---@class AtlasPullsDiffConfig
---@field open_cmd AtlasPullsDiffOpenCommand|string|nil
---@field layout "side-by-side"|"inline"|nil
---@field compact boolean|nil
---@field comment_display "virtual_lines"|"virtual_text"|nil
---@field explorer AtlasPullsDiffExplorerConfig|nil
---@field review_panel AtlasPullsDiffReviewPanelConfig|nil
---@field lsp AtlasPullsDiffLspConfig|nil
---@field signs AtlasPullsDiffSignsConfig|nil
---@field winbar boolean|nil

---@class AtlasPullsCommentTemplate
---@field label string
---@field text string

---@class AtlasPullsCommentTemplatesConfig
---@field insert_mode boolean|nil
---@field items AtlasPullsCommentTemplate[]

---@class AtlasPullsCustomActionContext
---@field repo_path string|nil
---@field pr PullRequest
---@field user AtlasUser|nil
---@field write fun(text: string)

---@class AtlasPullsCustomAction
---@field id string
---@field label string
---@field icon string|nil
---@field confirm string|(fun(pr: PullRequest): string)|nil
---@field run fun(pr: PullRequest, ctx: AtlasPullsCustomActionContext, done: fun(ok: boolean|nil, message: string|nil))

-- Configs

---@class AtlasOAuthConfig
---@field client_id string OAuth application client id.
---@field scopes string[]|nil Requested scopes; provider defaults when unset.

---@class AtlasProvidersConfig
---@field azure AtlasAzureConfig|nil
---@field bitbucket AtlasBitbucketConfig|nil
---@field github AtlasGitHubConfig|nil
---@field gitlab AtlasGitLabConfig|nil
---@field gitea AtlasGiteaConfig|nil
---@field forgejo AtlasForgejoConfig|nil
---@field jira AtlasJiraConfig|nil

---@class AtlasPullsConfig
---@field git_transport AtlasGitTransport|nil Git transport for Atlas-managed repositories (default: "https").
---@field repo_config AtlasPullsRepoConfig|nil
---@field description AtlasPullsDescriptionConfig|nil
---@field worktree AtlasPullsWorktreeConfig|nil
---@field diff AtlasPullsDiffConfig|nil
---@field delete_notes boolean|nil
---@field default_merge_method AtlasMergeMethod|nil
---@field default_delete_source_branch boolean|nil
---@field comment_templates AtlasPullsCommentTemplatesConfig|nil
---@field custom_actions AtlasPullsCustomAction[]|nil
---@field columns (fun(columns: AtlasListColumn[], ctx: { layout: AtlasPullsViewLayout, provider: AtlasPullsProviderId|nil, view: AtlasPullsViewConfig|nil }): AtlasListColumn[])|nil Changes the columns of the pull request lists.
---@field azure AtlasAzurePullsConfig|nil
---@field bitbucket AtlasBitbucketPullsConfig|nil
---@field github AtlasGitHubPullsConfig|nil
---@field gitlab AtlasGitLabPullsConfig|nil
---@field gitea AtlasGiteaPullsConfig|nil
---@field forgejo AtlasForgejoPullsConfig|nil

---@class AtlasIssuesCustomActionContext
---@field issue Issue|nil
---@field user AtlasUser|nil
---@field write fun(text: string)

---@class AtlasIssuesCustomAction
---@field id string
---@field label string
---@field icon string|nil
---@field confirm string|(fun(issue: Issue): string)|nil
---@field run fun(issue: Issue, ctx: AtlasIssuesCustomActionContext, done: fun(ok: boolean|nil, message: string|nil))

---@class AtlasIssuesConfig
---@field azure AtlasAzureIssuesConfig|nil
---@field with_relationships boolean|nil
---@field custom_actions AtlasIssuesCustomAction[]|nil
---@field columns (fun(columns: AtlasListColumn[], ctx: { layout: AtlasIssuesViewLayout, provider: AtlasIssuesProviderId|nil, view: AtlasIssuesViewConfig|nil }): AtlasListColumn[])|nil Changes the columns of the issue lists.
---@field github AtlasGitHubIssuesConfig|nil
---@field gitlab AtlasGitLabIssuesConfig|nil
---@field gitea AtlasGiteaIssuesConfig|nil
---@field forgejo AtlasForgejoIssuesConfig|nil
---@field jira AtlasJiraIssuesConfig|nil

-- Config

---@class AtlasUIStatuslineConfig
---@field enable? boolean|fun(buf: integer, win: integer): boolean Predicate for where Atlas's statusline is shown (default: true)
---@field layout? fun(buf: integer, win: integer, ctx: AtlasStatuslineContext): AtlasStatuslineLayout|nil
---@field show_hints? boolean

---@alias AtlasPickerBackendOpts table|fun(opts: table, request: AtlasPickerRequest): table|nil

---@class AtlasUIPickerConfig
---@field backend AtlasPickerName|nil
---@field opts { snacks: AtlasPickerBackendOpts|nil, ["fzf-lua"]: AtlasPickerBackendOpts|nil }|nil Extra options merged into what Atlas passes to the picker backend

---@class AtlasUIConfig
---@field statusline AtlasUIStatuslineConfig|nil
---@field picker AtlasUIPickerConfig|nil

---@class AtlasBufferConfig
---@field listed boolean|nil Make the main Atlas dashboard a listed buffer (default: false)
---@field notes boolean|nil Experimental: show your branch notes in your files (default: false)
---@field completion string[]|nil Filetypes that get reference and mention completions, e.g. { "gitcommit", "markdown" } (default: {})

---@class AtlasCacheTtlsConfig
---@field projects number|nil Seconds selection lists stay fresh (default: 86400)
---@field details number|nil Seconds item details stay fresh (default: 60)

---@class AtlasConfig
---@field ui AtlasUIConfig|nil
---@field buffer AtlasBufferConfig|nil
---@field providers AtlasProvidersConfig|nil
---@field pulls AtlasPullsConfig|nil
---@field issues AtlasIssuesConfig|nil
---@field cache_ttls AtlasCacheTtlsConfig|nil
---@field keymaps AtlasKeymapsConfig|nil  -- see core/keymaps.lua for type

local M = {}

---@type AtlasConfig
local defaults = {
	ui = {
		statusline = {
			enable = true,
			layout = nil,
			show_hints = false,
		},
		picker = {
			backend = "auto",
			opts = {},
		},
	},
	buffer = {
		listed = false,
		notes = false,
		completion = {},
	},
	cache_ttls = {
		projects = 86400,
		details = 60,
	},
	pulls = {
		git_transport = "https",
		delete_notes = false,
		default_merge_method = "merge",
		default_delete_source_branch = false,
		description = {
			include_summary = true,
			include_commit_hashes = true,
			include_related = true,
			include_diffstat = false,
		},
		comment_templates = {
			insert_mode = true,
			items = {
				{ label = "Praise", text = "praise: " },
				{ label = "Nitpick", text = "nitpick: " },
				{ label = "Suggestion", text = "suggestion: " },
				{ label = "Issue", text = "issue: " },
				{ label = "Todo", text = "todo: " },
				{ label = "Question", text = "question: " },
				{ label = "Thought", text = "thought: " },
				{ label = "Chore", text = "chore: " },
				{ label = "Note", text = "note: " },
			},
		},
		worktree = {
			dir = nil,
			link = {},
			on_create = nil,
			create = nil,
			remove = nil,
		},
		diff = {
			open_cmd = "auto",
			layout = "inline",
			compact = true,
			comment_display = "virtual_lines",
			signs = {
				comment = "┃",
				changed = "»",
				outdated = "~",
				added = "A",
				modified = "M",
				deleted = "D",
				renamed = "R",
				copied = "C",
				type_changed = "T",
				conflicted = "!",
			},
			winbar = true,
			review_panel = {
				hidden = true,
				height = 10,
			},
			lsp = {
				enabled = false,
			},
			explorer = {
				grouped = true,
				hidden = false,
				commits = {
					hidden = true,
					height = 35,
				},
				width = 40,
				initial_focus = "explorer",
				preview = false,
				focus_on_select = false,
				ignore = { ".git/**", ".jj/**" },
			},
		},
	},
	issues = {
		with_relationships = true,
		jira = {
			project_config = {
				story_points_field = "customfield_10016",
				issue_types = {
					epic = { icon = "", hl_group = "AtlasJiraEpic" },
					story = { icon = "󰃀", hl_group = "AtlasTextPositive" },
					task = { icon = "", hl_group = "AtlasLogInfo" },
					bug = { icon = "", hl_group = "AtlasLogError" },
					subtask = { icon = "󰩊", hl_group = "AtlasLogInfo" },
				},
				status_icons = {
					new = "●",
					indeterminate = "",
					done = "",
				},
			},
		},
	},
	keymaps = {
		ui = {
			next_item = "j",
			previous_item = "k",
			previous_column = "h",
			next_column = "l",
			first_item = "gg",
			last_item = "G",
			select = { "<CR>", "o" },
			submit = "<C-s>",
			help = "g?",
			close = "q",
			delete = "dd",
			comments = {
				add = { "a", "i" },
				reply = "c",
				edit = "e",
				react = "gr",
				toggle_resolved = "x",
				apply_suggestion = "ga",
				upvote = "gu",
			},
			toggle_panel = "p",
			cycle_layout = "t",
			toggle_fold = "za",
			toggle_all_folds = "zA",
			toggle_description_mode = "<leader>m",
			previous_panel_tab = "<S-Tab>",
			next_panel_tab = "<Tab>",
			notifications = {
				open = "N",
				mark_read = "r",
				mark_done = "d",
			},
			toggle_subscription = "gS",
			toggle_star = "*",
			refresh = "r",
			refresh_view = "R",
			next_page = "]p",
			previous_page = "[p",
			open_actions = "A",
			open_in_browser = "gx",
			open_references = "gl",
			open_repository = "go",
			copy_id = "y",
			copy_url = "gy",
			show_details = "K",
			search = "?",
			edit_search = "i",
		},
		picker = {
			next_item = { "<Down>", "<C-n>", "<C-j>" },
			previous_item = { "<Up>", "<C-p>", "<C-k>" },
			select = { "<CR>", "<C-s>" },
			toggle = "<Tab>",
			close = { "q", "<Esc>" },
		},
		pulls = {
			open_diff = "gd",
			checkout = "gc",
			edit_pr = "ge",
			stack = {
				next = "]s",
				prev = "[s",
			},
			pipelines = {
				next_job = { "]j", "<Tab>" },
				previous_job = { "[j", "<S-Tab>" },
				show_history = "gH",
				toggle_raw_logs = "gL",
				toggle_auto_refresh = "gR",
				toggle_config = "gC",
			},
			review = {
				show_details = "K", -- File/commit details.
				toggle_file_reviewed = "-",
				next_comment = "]c",
				prev_comment = "[c",
				next_unresolved = "]x",
				prev_unresolved = "[x",
				next_note = "]n",
				prev_note = "[n",
				next_commit = "]r",
				prev_commit = "[r",
				add_comment = "c",
				submit_comment = "C",
				add_suggestion = "s",
				submit_suggestion = "S",
				add_note = "<leader>n",
				note_type = "!",
				approve = "<leader>ga",
				request_changes = "<leader>gr",
				submit_review = "<leader>gs",
				add_task = "<leader>t",
				comment_templates = "gT",
				view = {
					external_help = "gA", -- External diff viewer help.
					toggle_review_panel = "gR",
					toggle_detail_panel = "gD",
					toggle_comments = "gH",
					toggle_edit = "gE",
				},
				explorer = {
					toggle_commits = "gC",
					next_unreviewed_file = "]u",
					prev_unreviewed_file = "[u",
					find_file = "<leader>f",
				},
				panel = {
					cycle_filter = "f",
				},
				-- Built-in navigation; external viewers use their own keys.
				atlas = {
					next_file = { "]f", "<Tab>" },
					prev_file = { "[f", "<S-Tab>" },
					toggle_explorer = "<leader>b",
					focus_explorer = "<leader>e",
					open_file = "gf",
					discard_changes = "X",
					toggle_view_mode = "i",
					next_hunk = "]h",
					prev_hunk = "[h",
					toggle_layout = "t",
					toggle_compact = "gc",
				},
			},
			filters = {
				open = "gpo",
				merged = "gpm",
				declined = "gpd",
			},
			merge = {
				method = "gm",
				delete_branch = "gd",
			},
		},
		issues = {
			transition_issue = "gs",
			change_assignee = "ga",
			change_reporter = "gr",
			edit_issue = "ge",
			create_issue = "c",
		},
		editor = {
			assignees = "ga",
			labels = "gl",
			milestone = "gm",
			due_date = "gd",
			reporter = "gR",
			reviewers = "gr",
			base = "gb",
			draft = "gD",
			issue_type = "gt",
			fields = "gf",
			templates = "gT",
			delete_template = "<C-d>",
			paste_image = "gp",
		},
	},
}

---@type AtlasConfig
M.options = vim.deepcopy(defaults)

---@param buf integer
---@param win integer
---@return boolean
function M.statusline_enabled(buf, win)
	local enable = M.options.ui.statusline.enable
	if type(enable) ~= "function" then
		return enable ~= false
	end
	return enable(buf, win) == true
end

---@return string
function M.diff_command()
	local command = vim.trim(M.options.pulls.diff.open_cmd or "auto")
	if command ~= "auto" and command ~= "" then
		return command
	end

	for _, candidate in ipairs({ "CodeDiff", "DiffviewOpen" }) do
		if vim.fn.exists(":" .. candidate) == 2 then
			return candidate
		end
	end
	return "AtlasDiff"
end

---@param id AtlasProviderId
---@return table|nil
function M.provider_options(id)
	local providers = type(M.options.providers) == "table" and M.options.providers or nil
	local options = providers and providers[id] or nil
	return type(options) == "table" and options or nil
end

---Returns the freshness window for a cache class.
---@param class "projects"|"details"
---@return number
function M.cache_ttl(class)
	local ttls = type(M.options.cache_ttls) == "table" and M.options.cache_ttls or {}
	local value = tonumber(ttls[class])
	if value ~= nil then
		return value
	end
	if class == "details" then
		return 60
	end
	return 86400
end

---@param id AtlasProviderId
---@param domain "pulls"|"issues"
---@return table|nil
function M.domain_options(id, domain)
	local section = type(M.options[domain]) == "table" and M.options[domain] or nil
	local options = section and section[id] or nil
	return type(options) == "table" and options or nil
end

-- Setup

---@param opts AtlasConfig|table|nil
function M.setup(opts)
	local resolved = vim.deepcopy(opts or {})
	M.options = vim.tbl_deep_extend("force", vim.deepcopy(defaults), resolved)

	--TODO: Remove at some point. keymaps.editor.complete triggered the old completion engine.
	if vim.tbl_get(resolved, "keymaps", "editor", "complete") ~= nil then
		M.options.keymaps.editor.complete = nil
		require("atlas.core.notify").warn(
			"keymaps.editor.complete was removed. Trigger completion with your completion plugin or <C-x><C-o>"
		)
	end

	--TODO: Remove at some point. listed_buffer used to live under ui.
	local listed = vim.tbl_get(resolved, "ui", "listed_buffer")
	if listed ~= nil and vim.tbl_get(resolved, "buffer", "listed") == nil then
		M.options.buffer.listed = listed
		require("atlas.core.notify").warn("ui.listed_buffer moved to buffer.listed")
	end

	--TODO: Remove at some point. ui.picker used to be just the backend name.
	local picker = vim.tbl_get(resolved, "ui", "picker")
	if type(picker) == "string" then
		M.options.ui.picker = { backend = picker, opts = {} }
		require("atlas.core.notify").warn("ui.picker moved to ui.picker.backend")
	end

	if M.options.ui.statusline.enable ~= false then
		vim.opt.laststatus = 3
	end

	-- " example.atlassian.net/ " -> https://example.atlassian.net
	for _, id in ipairs({ "azure", "forgejo", "gitea", "gitlab", "jira" }) do
		local options = M.provider_options(id) or {}
		if type(options.base_url) == "string" then
			local base_url = vim.trim(options.base_url):gsub("/+$", "")
			if base_url ~= "" and not base_url:match("^%a+://") then
				base_url = "https://" .. base_url
			end

			options.base_url = base_url
		end
	end
end

return M
