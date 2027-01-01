-- Provider Interface
--------------------------------------------------------------------------------

---@class IssuesViewConfig : AtlasIssuesViewConfig

---@class AtlasIssuesBookmarkConfig
---@field layout AtlasIssuesViewLayout|nil

---@class IssuesFetchOpts
---@field force_refresh boolean|nil
---@field pagelen number|nil
---@field cursor string|nil

---@class IssuesPage
---@field items Issue[]
---@field statuses IssueStatus[]|nil
---@field query string|nil
---@field next_cursor string|nil
---@field total_pages integer|nil

---@class IssueStatus
---@field id string
---@field name string

---@class IssuesProvider
---@field id AtlasIssuesProviderId
---@field name string
---@field icon string
---@field hl_group string
---@field views fun(): IssuesViewConfig[]
---@field issue_ref fun(target: AtlasTarget): IssueRef|nil
---@field search_view fun(opts: { repository?: string, query?: string }): IssuesViewConfig For Jira, `repository` is a project key. Without a query, the view lists the open issues.
---@field capabilities IssuesProviderCapabilities
---@field shared AtlasProviderCapabilities

---@class IssuesProviderCapabilities
---@field actions AtlasAction[]|nil
---@field core IssuesCoreCapability
---@field comments IssuesCommentsCapability|nil
---@field ui IssuesUICapability|nil

---@class IssuesCoreCapability
---@field fetch_issues fun(view: IssuesViewConfig, opts: IssuesFetchOpts, on_done: fun(page: IssuesPage, err: string|nil)): { cancel: fun() }|nil
---@field fetch_by_refs fun(refs: IssueRef[], opts: IssuesFetchOpts, on_done: fun(issues: Issue[], err: string|nil)): { cancel: fun() }|nil
---@field fetch_issue fun(ref: IssueRef, opts: IssuesFetchOpts|nil, on_done: fun(details: IssueDetails|nil, err: string|nil)): { cancel: fun() }|nil

---@class IssuesCommentsCapability
---@field fetch_activity (fun(issue: Issue, opts: IssuesFetchOpts|nil, on_done: fun(entries: IssueActivityEntry[]|nil, err: string|nil)): { cancel: fun() }|nil)|nil
---@field fetch_conversation (fun(issue: Issue, opts: { force_refresh: boolean|nil }|nil, on_done: fun(conversation: IssueConversation|nil, err: string|nil)): { cancel: fun() }|nil)|nil
---@field add_comment (fun(issue: Issue, content: string, opts: { parent?: IssueComment }|nil, on_done: fun(comment: IssueComment|nil, err: string|nil)): { cancel: fun() }|nil)|nil
---@field edit_comment (fun(issue: Issue, comment: IssueComment, content: string, on_done: fun(comment: IssueComment|nil, err: string|nil)): { cancel: fun() }|nil)|nil
---@field delete_comment (fun(issue: Issue, comment: IssueComment, on_done: fun(ok: boolean, err: string|nil)): { cancel: fun() }|nil)|nil
---@field reactions AtlasReactionsCapability|nil

---@class IssuesUICapability
---@field detail IssuesProviderDetail|nil
---@field repository { pages: RepositoryPage[] }|nil

--------------------------------------------------------------------------------
-- Detail interface
--------------------------------------------------------------------------------

---@class IssuesProviderDetail
---@field header_fields (fun(issue: Issue, details: IssueDetails|nil, loading: boolean): IssuesDetailHeaderField[])|nil
---@field chips (fun(issue: Issue, details: IssueDetails|nil, loading: boolean): IssuesDetailChip[])|nil
---@field tabs (fun(): IssuesDetailTabDefinition[])|nil

--------------------------------------------------------------------------------
-- Detail types
--------------------------------------------------------------------------------

---@class IssuesDetailHeaderField
---@field label string
---@field value string
---@field hl string|table[]|nil hl group name, or list of {start_col, end_col, hl_group} relative to the value

---@class IssuesDetailChip
---@field label string
---@field hl string|nil

---@class IssuesDetailTabModule
---@field render fun(issue: Issue, details: IssueDetails|nil, width: integer): string[], table[], table<integer, table>|nil
---@field on_select (fun(issue: Issue, refresh: fun(), opts: { force_refresh: boolean|nil }|nil))|nil
---@field reset fun()|nil
---@field activate (fun(buf: integer, refresh: fun()))|nil
---@field deactivate (fun(buf: integer))|nil
---@field is_loading (fun(): boolean)|nil
---@field is_selectable_line (fun(lnum: integer, entry: table): boolean)|nil
---@field open_in_browser (fun(issue: Issue, entry: table): boolean|nil)|nil
---@field show_details (fun(issue: Issue, entry: table|nil))|nil
---@field hints (fun(): AtlasKeymapActionId[])|nil

---@class IssuesDetailTabDefinition
---@field key string
---@field label string
---@field icon AtlasIconStyle|nil
---@field mod IssuesDetailTabModule
