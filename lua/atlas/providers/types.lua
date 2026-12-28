---@class AtlasUser
---@field id string|nil
---@field name string
---@field username string|nil

---@class AtlasReaction
---@field name string
---@field count integer
---@field users AtlasUser[]|nil Who reacted, when the provider returns it (GitHub: first 10 only). So in the future maybe we can fetch that data async when the picker opens ?
---@field reacted boolean|nil Whether the current user reacted

---@class AtlasReactionOption
---@field name string
---@field key string|nil API key, when it differs from the name

---@class AtlasReactionsCapability
---@field options AtlasReactionOption[]
---@field add fun(target: Issue|PullRequest|GitHubDiscussionDetails, comment: IssueComment|PullsComment|GitHubDiscussionComment, key: string, on_done: fun(ok: boolean, err: string|nil)): { cancel: fun() }|nil
---@field remove (fun(target: Issue|PullRequest|GitHubDiscussionDetails, comment: IssueComment|PullsComment|GitHubDiscussionComment, key: string, on_done: fun(ok: boolean, err: string|nil)): { cancel: fun() }|nil)|nil

---@class AtlasImagesCapability
---@field download fun(url: string, ref: string|nil, on_done: fun(content?: string, err?: string)): { cancel: fun() }
---@field upload (fun(path: string, opts: { repository?: string, pr?: PullRequestRef, issue?: IssueRef }, on_done: fun(url?: string, err?: string)): { cancel: fun() }|nil)|nil

---@class AtlasOAuthCapability
---@field source fun(): AtlasOAuthSource|nil, string|nil
---@field login fun(opts: AtlasOAuthLoginOptions|nil, callback: fun(token: AtlasOAuthToken|nil, err: string|nil)): { cancel: fun() }|nil
---@field ensure fun(callback: fun(token: string|nil, err: string|nil)): { cancel: fun() }|nil
---@field token fun(): AtlasOAuthToken|nil
---@field logout fun(): string|nil

---@class AtlasProviderCapabilities
---@field repository AtlasRepositoryCapability|nil
---@field notifications AtlasNotificationsCapability|nil
---@field users AtlasUsersCapability|nil
---@field images AtlasImagesCapability|nil
---@field oauth AtlasOAuthCapability|nil
---@field completion table<string, AtlasCompletionSource>|nil
---@field fetch_links (fun(kind: "pr"|"issue", entity: PullRequest|Issue, opts: { force_refresh: boolean|nil }|nil, on_done: fun(links: AtlasLink[]|nil, err: string|nil)): { cancel: fun() }|nil)|nil

---@class AtlasAction
---@field id string
---@field label string
---@field icon string|nil
---@field hidden boolean|nil
---@field confirm string|(fun(context: table): string)|nil
---@field is_available (fun(context: table): boolean, string|nil)|nil
---@field run fun(context: table, on_done: fun(result: any, err: string|nil)): boolean|{ cancel: fun() }|nil

---@class AtlasUsersCapability
---@field fetch_user fun(on_done: fun(user: AtlasUser|nil, err: string|nil)): { cancel: fun() }|nil
---@field list_members (fun(project_path: string, query: string|nil, on_done: fun(users: AtlasUser[]|nil, err: string|nil)): { cancel: fun() }|nil)|nil
---@field get_assignable_users (fun(slug: string, query: string|nil, on_done: fun(users: AtlasUser[]|nil, err: string|nil)): { cancel: fun() }|nil)|nil

---@alias AtlasRelationship
---| "closes"
---| "closed by"
---| "blocks"
---| "blocked by"
---| "is blocked by"
---| "parent"
---| "sub-issue"
---| "child"
---| "references"
---| "referenced by"
---| "relates to"
---| "linked"
---| string

---@class AtlasLink
---@field url string
---@field key string|nil
---@field title string|nil
---@field relationship AtlasRelationship|nil

---@class AtlasRepository
---@field id string
---@field name string
---@field owner string
---@field repo_name string
---@field html_url string|nil
---@field full_name string

---@class AtlasRepositoryDetails : AtlasRepository
---@field description string|nil
---@field topics string[]|nil
---@field size number|nil
---@field default_branch string|nil
---@field is_private boolean|nil
---@field readme string|nil
---@field created_on string|nil
---@field stars number|nil
---@field watchers number|nil
---@field forks number|nil

---@class AtlasRepositoryBranch
---@field name string
---@field hash string
---@field date string|nil
---@field message string|nil
---@field author string|nil
---@field ["protected"] boolean|nil
---@field api_url string|nil

---@class AtlasRepositoryTag
---@field name string
---@field hash string
---@field tag_date string|nil
---@field description string|nil
---@field message string|nil
---@field author string|nil
---@field url string|nil

---@class AtlasRepositoryReleaseAsset
---@field name string
---@field url string
---@field size number|nil
---@field downloads number|nil

---@class AtlasRepositoryRelease
---@field id string
---@field name string
---@field tag string
---@field url string
---@field published_at string|nil
---@field draft boolean|nil
---@field prerelease boolean|nil

---@class AtlasRepositoryReleaseDetails : AtlasRepositoryRelease
---@field description string
---@field author string|nil
---@field assets AtlasRepositoryReleaseAsset[]

---@class AtlasRepositoryCapability
---@field fetch_details fun(repo: AtlasRepository, on_done: fun(repo: AtlasRepositoryDetails|nil, err: string|nil)): { cancel: fun() }|nil
---@field fetch_branches fun(repo: AtlasRepository, opts: { cursor?: string, search?: string }, on_done: fun(branches: AtlasRepositoryBranch[]|nil, err: string|nil, next_cursor: string|nil)): { cancel: fun() }|nil
---@field fetch_tags fun(repo: AtlasRepository, opts: { cursor?: string, search?: string }, on_done: fun(tags: AtlasRepositoryTag[]|nil, err: string|nil, next_cursor: string|nil)): { cancel: fun() }|nil
---@field fetch_releases (fun(repo: AtlasRepository, on_done: fun(releases: AtlasRepositoryRelease[]|nil, err: string|nil)): { cancel: fun() }|nil)|nil
---@field fetch_release (fun(repo: AtlasRepository, opts: { id?: string, tag?: string }, on_done: fun(release: AtlasRepositoryReleaseDetails|nil, err: string|nil, status?: integer)): { cancel: fun() }|nil)|nil
---@field delete_branch (fun(repo: AtlasRepository, branch: AtlasRepositoryBranch, on_done: fun(ok: boolean, err: string|nil)): { cancel: fun() }|nil)|nil
