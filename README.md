[![Neovim](https://img.shields.io/badge/Neovim-0.10+-blue.svg)](https://neovim.io/)
[![Version](https://img.shields.io/github/v/tag/emrearmagan/atlas.nvim.svg)](https://github.com/emrearmagan/atlas.nvim/tags)
[![CI](https://github.com/emrearmagan/atlas.nvim/actions/workflows/ci.yml/badge.svg)](https://github.com/emrearmagan/atlas.nvim/actions/workflows/ci.yml)
[![License](https://img.shields.io/github/license/emrearmagan/atlas.nvim?style=flat-square&color=blue)](LICENSE)
[![Playground](https://img.shields.io/badge/Playground-try_it-blue.svg)](https://playground.atlasnvim.dev)

# atlas.nvim

Review pull requests and manage issues across GitHub, GitLab, Bitbucket, Azure DevOps, Gitea, Forgejo, Jira and Linear without leaving your editor.

<p>
  <img alt="GitHub" src="https://img.shields.io/badge/GitHub-181717?style=flat-square&logo=github&logoColor=white">
  <img alt="Bitbucket" src="https://img.shields.io/badge/Bitbucket-0052CC?style=flat-square&logo=bitbucket&logoColor=white">
  <img alt="GitLab" src="https://img.shields.io/badge/GitLab-FC6D26?style=flat-square&logo=gitlab&logoColor=white">
  <img alt="Azure DevOps" src="https://img.shields.io/badge/Azure_DevOps-0078D7?style=flat-square">
  <img alt="Gitea" src="https://img.shields.io/badge/Gitea-609926?style=flat-square&logo=gitea&logoColor=white">
  <img alt="Forgejo" src="https://img.shields.io/badge/Forgejo-FB923C?style=flat-square&logo=forgejo&logoColor=white">
  <img alt="Jira" src="https://img.shields.io/badge/Jira-0052CC?style=flat-square&logo=jira&logoColor=white">
  <img alt="Linear" src="https://img.shields.io/badge/Linear-5E6AD2?style=flat-square&logo=linear&logoColor=white">
</p>

<img alt="github" src="https://github.com/user-attachments/assets/08281971-0c9f-404f-a106-4aede061b770" />

> [!CAUTION]
> **Still in early development, will have breaking changes!**

**Quick links**

- [Configuration](#configuration)
  - [Authentication](#authentication)
- [Pull requests](#pulls)
  - [GitHub](#github)
  - [GitLab](#gitlab)
  - [Bitbucket](#bitbucket)
  - [Azure DevOps](#azure)
  - [Gitea and Forgejo](#gitea)
- [Issues](#issues)
  - [GitHub](#github-issues)
  - [GitLab](#gitlab-issues)
  - [Jira](#jira)
  - [Azure DevOps](#azure-issues)
  - [Gitea and Forgejo](#gitea-issues)
  - [Linear](#linear)
- [Customization](#customization)
- [Commands](#commands)
- [Keymaps](#keymaps)

## Installation

<details>
<summary><strong>Using <a href="https://github.com/folke/lazy.nvim">lazy.nvim</a></strong></summary>

```lua
{
  "emrearmagan/atlas.nvim",
  dependencies = {
    "nvim-tree/nvim-web-devicons", -- optional but recommended; or "nvim-mini/mini.icons"
    "esmuellert/codediff.nvim", -- optional (PullRequest diff)
    "sindrets/diffview.nvim", -- optional; or "dlyongemallo/diffview-plus.nvim"
    "folke/snacks.nvim", -- optional (picker, image previews with `image` enabled)
    "ibhagwan/fzf-lua", -- optional (picker)
  },
  -- See Configuration below
  ---@type AtlasConfig
  opts = {},
}
```

</details>

<details>
<summary><strong>Using <a href="https://neovim.io/doc/user/pack/#vim.pack">vim.pack</a> (Neovim 0.12+)</strong></summary>

```lua
vim.pack.add({
  "https://github.com/emrearmagan/atlas.nvim",
})

-- See Configuration below
require("atlas").setup({})
```

</details>

<details>
<summary><strong>Requirements</strong></summary>

- Neovim: `0.10+`
- `git` and `curl` 7.83+ on `$PATH`
- Jira: Jira Cloud REST API v3 (`*.atlassian.net`) or Jira Server REST API v2
- Bitbucket: Bitbucket Cloud REST API 2.0 (`api.bitbucket.org`)
- GitHub: GitHub CLI (`gh`)
- GitLab: GitLab 17.7+ (`gitlab.com` or self-hosted)
- Azure DevOps: `dev.azure.com`
- Gitea: Gitea 1.27+ (`gitea.com` or self-hosted)
- Forgejo: Forgejo 15+ (`codeberg.org` or self-hosted)
- Linear: `api.linear.app`
- Images: snacks.nvim with `image` enabled, or Neovim 0.13+

</details>

> [!tip]
> It's a good idea to run `:checkhealth atlas` to see if everything is set up correctly.

## Review Pull Requests

<img alt="AtlasDiff" src="https://github.com/user-attachments/assets/4f9f9628-fdad-492f-abe4-2b59a0f0f2e3">

Run `:Atlas review` in a Git repository to pick a pull request, or pass a PR URL directly. It opens in your configured diff viewer.

- Browse files, commits, hunks, and review history.
- Review commit by commit or a range of commits.
- Comment, react, suggest changes, manage threads, or leave notes.
- Track tasks, checklists, and reviewed files.
- Submit, approve, request changes, or merge.
- Edit the pull request's files in a separate worktree, then commit and push them to its branch.
- Apply review suggestions, one from the comment popup or several at once from the actions menu.

> [!NOTE]
> **Alternative viewers:** [CodeDiff](https://github.com/esmuellert/codediff.nvim) requires **v3.0.0 or newer**. [Diffview](https://github.com/sindrets/diffview.nvim) and [Diffview-plus](https://github.com/dlyongemallo/diffview-plus.nvim) are also supported. These viewers can display Atlas comment, task, and note overlays, but their integrations rely on plugin internals and may break after upstream changes.

<details>
<summary><strong>More Features</strong></summary>

### Notes

Notes let you leave something on the diff of a pull request or branch without posting it. Each note is attached to a file, or to lines in it, and can be an `ISSUE`, `SUGGESTION`, `NOTE`, or `PRAISE`. Add a file note from the file explorer, or a note on your branch from any file with `:Atlas notes add`. `:Atlas hover` shows the note under the cursor to edit, resolve or delete it. `:Atlas export notes` copies them as a Markdown list.

<img alt="notes" src="https://github.com/user-attachments/assets/ab7b054f-5c41-4b37-bb9b-a6a36ca8a86e" />

<details>
<summary><strong>Script and integration</strong></summary>

For scripts, use `bin/atlas-notes` to list, add, update, or delete notes. Notes added there appear in AtlasDiff, CodeDiff, Diffview, Diffview-plus, and `:Atlas notes`:

```sh
./bin/atlas-notes add \
  --target https://github.com/owner/repository/pull/123 \
  --commit 3f2a9c1e \
  --file lua/review_queue.lua --start-line 19 \
  --type suggestion --body "Should this be a bool?"

./bin/atlas-notes list --target github.com/owner/repository/pr-123
./bin/atlas-notes list --branch feat/login
./bin/atlas-notes update --target github.com/owner/repository/pr-123 --id note_1a2b3c --resolved true
./bin/atlas-notes delete --target github.com/owner/repository/pr-123 --id note_1a2b3c
```

My dotfiles include a [Pi extension that wraps this script](https://github.com/emrearmagan/dotfiles/blob/main/config/pi/extensions/atlas-notes.ts) so review agents can list and add notes.

</details>

### LSP for Reviews

Use your configured language servers for hover and go-to-definition on the new side of AtlasDiff or CodeDiff.

The diff uses a temporary worktree as the working directory of its tab, removed when the diff closes. Configure it under `pulls.worktree`, for example to reuse your dependencies and generate code for each review:

```lua
pulls = {
  -- ctx is { dir, repo_root, head_sha, pr }.
  worktree = {
    dir = function(ctx) -- defaults to the Neovim cache
      return ctx.repo_root .. "-worktrees/" .. vim.fs.basename(ctx.dir) -- <repo>-worktrees/pr-123
    end,
    link = { "node_modules" },
    on_create = function(ctx, done, write)
      local function output(_, data)
        if data then write(data) end
      end
      vim.system({ "npm", "run", "codegen" }, { cwd = ctx.dir, stdout = output, stderr = output }, done)
    end,
    -- Set both to use another tool, such as worktrunk:
    -- create = function(ctx, done) ... done(path) end, -- or done(nil, err)
    -- remove = function(ctx, done) ... done() end, -- ctx.dir is the path from create
  },
},
```

<img alt="lsp-support" src="https://github.com/user-attachments/assets/a5a51c9d-0fd7-4141-828f-fd433435dbaf" />

### Repository browser

<img alt="repository" src="https://github.com/user-attachments/assets/2462e7ce-7e80-4d6c-badc-d2112c808e12" />

Browse a repository's README, pull requests, issues, discussions, builds, branches, tags and releases. Use `:Atlas browse .` for the current repository, or pass a repository URL.

### Pipelines

<img alt="View pipelines" src="https://github.com/user-attachments/assets/34b76468-6f91-46ee-a86d-608187060a13">

View pipelines and their jobs, inspect their status, and read job logs directly in Atlas.

Use `:Atlas pipelines <target>` with a branch name, PR URL or number (`123`, `#123`, or GitLab `!123`), or a build URL. Branch names use the local repository; `:Atlas pipelines .` opens builds for the current branch.

<details>
<summary><strong>Configuration</strong></summary>

Pipelines use your provider's CI by default. Set `ci.backend` to use your own. For Bamboo on Bitbucket, use `require("atlas.pulls.pipelines.bamboo").new(opts)` with `host`, `user`, and `password`.

```lua
providers = {
  github = {
    ci = {
      backend = {
        fetch = function(context, opts, done)
          -- Fetch the pull request's or branch's pipelines with their stages and jobs.
          done({}, nil)
        end,
        fetch_pipeline = function(context, pipeline, done)
          -- Fetch one pipeline with its stages and jobs.
          done(pipeline, nil)
        end,
        fetch_job = function(context, pipeline, job, done)
          -- Fetch the updated job, including any steps.
          done(job, nil)
        end,
        fetch_job_log = function(context, pipeline, job, done)
          -- Fetch the job's raw log output.
          done({ raw = "Your log output here" }, nil)
        end,
        parse = function(log)
          -- Return cleaned lines or your own nested groups.
          return log.lines
        end,
        actions = {
          -- Add your actions here.
        },
      },
      highlights = {
        { pattern = "^FAIL%s", level = "error" },
        { pattern = "deprecated", level = "warn", hl_group = "DiagnosticWarn" },
      },
    },
  },
}
```

`ci.highlights` controls log highlighting using Lua patterns. Set `level` for a severity color or `hl_group` for an existing Neovim highlight group.

</details>

### Custom actions

<img alt="Atlas custom action" src="https://github.com/user-attachments/assets/6d1ebd15-0c48-47d2-b108-b281d492827c">

Add project-specific actions to pull requests and issues. Custom actions receive the current item and provider context, making it possible to call local scripts, open repositories in tmux, copy branch names, or connect Atlas to your own tooling.

<details>
<summary><strong>Configuration</strong></summary>

```lua
pulls = {
  repo_config = {
    paths = {
      ["your-workspace/*"] = "~/code/repos/*",
    },
    settings = {},
  },
  custom_actions = {
    {
      id = "show_repo_status",
      label = "Show repository status",
      icon = "",
      confirm = "Show repository status?",
      ---@param pr PullRequest
      ---@param ctx AtlasPullsCustomActionContext
      ---@param done fun(ok: boolean|nil, message: string|nil)
      run = function(_, ctx, done)
        if not ctx.repo_path then
          done(false, "No repo path")
          return
        end

        local function write(_, data)
          if data then ctx.write(data) end
        end
        vim.system({ "git", "status", "--short" }, {
          cwd = ctx.repo_path,
          stdout = write,
          stderr = write,
        }, function(result)
          if result.code ~= 0 then
            done(false, "Failed to read repository status")
            return
          end
          done(true, "Repository status loaded")
        end)
      end,
    },
  },
},
issues = {
  custom_actions = {
    {
      id = "copy_branch_name",
      label = "Copy branch name",
      icon = "",
      ---@param issue Issue
      ---@param ctx AtlasIssuesCustomActionContext
      ---@param done fun(ok: boolean|nil, message: string|nil)
      run = function(issue, ctx, done)
        local branch = string.format("%s/%s", issue.key, issue.title:lower():gsub("%s+", "-"))
        vim.fn.setreg("+", branch)
        done(true, "Copied: " .. branch)
      end,
    },
  },
},
```

Use `ctx.write(text)` to show output and `done(ok, message)` to finish the action.

```lua
ctx.write("Running checks...\n")
done(true, "Checks passed")
```

</details>

### Create PRs and Issues

<p align="center">
  <img width="49%" alt="Create pull request" src="https://github.com/user-attachments/assets/dbaa5fcb-a701-419c-8ad6-a8803a0ffc7d">
  <img width="49%" alt="Create issue" src="https://github.com/user-attachments/assets/8fdc418c-2a29-4a8a-a748-a7daec021984">
</p>

Use `:Atlas create pr` to create a pull request from the current branch, or `:Atlas create issue` for a new issue. For pull requests, the description can be filled from your template, your commits, or your own generator.

### Bookmarks

<img alt="bookmarks" src="https://github.com/user-attachments/assets/c51d1fbd-29b3-41de-a398-122caf867447" />

Save searches as bookmarks, or star pull requests and issues to find them again quickly.

### Other features

- Compare branches or commits with `:Atlas diff main...HEAD`, or review, stage and edit your uncommitted changes with `:Atlas diff`.
- Search with GitHub queries or Jira JQL, with query completion.
- Type `#` or `!` to reference issues and pull requests, `@` to mention people and `:` for emoji while you write. References and mentions also work in your own files with `buffer.completion`.
- Use Conventional Comments templates or define your own.
- Save issue descriptions as templates and reuse them when creating issues.
- Close or reopen GitHub/GitLab issues and change Jira and Linear workflow states.
- Set GitHub issue types like Task, Bug or Feature.
- Jump between linked issues and pull requests and back, or browse related issues and sub-issues.
- See a GitHub PR's position in its stack (e.g. `2/5`) and step through the stack with `]s` / `[s`.
- Hide, reorder or add your own columns in pull request and issue lists, for example reviewer approvals, see [Customization](#customization).
- Read GitHub, GitLab and Linear notifications, open them in Atlas, and mark them as read or done.
- Open PR, issue and commit links, Jira keys or `owner/repo#12` in Atlas, and preview `#12` references in descriptions with `K`.
- See images in descriptions and comments, and paste images from your clipboard while writing.
- Remap shortcuts or assign multiple keys to the same action.
- Set local repository paths and PR templates per project.

</details>

## Configuration

```lua
{
  ui = {
    -- See Customization below.
    statusline = { ... },
    picker = {
      -- "auto", "default", "snacks", or "fzf-lua".
      backend = "auto",
      -- Extra snacks or fzf-lua options, a table or fun(opts, request).
      -- e.g. { snacks = { layout = { preset = "ivy" } } }
      opts = {},
    },
  },

  buffer = {
    -- Make the main Atlas dashboard a listed buffer.
    listed = false,
    -- Experimental: show your branch notes in your files.
    notes = false,
    -- Reference and mention completions in these filetypes, e.g. { "gitcommit", "markdown" }.
    completion = {},
  },

  -- See Authentication below.
  providers = {
    ---@type AtlasGitHubConfig
    github = {
      -- hostname = "github.company.com", -- Defaults to GH_HOST, then github.com.
      cache_ttl = 300, -- Set to 0 to disable caching.
    },

    ---@type AtlasGitLabConfig
    gitlab = {
      base_url = "https://gitlab.com",
      token = vim.env.GITLAB_TOKEN,
      cache_ttl = 300, -- Set to 0 to disable caching.
    },

    ---@type AtlasGiteaConfig
    gitea = {
      base_url = "https://gitea.example.com",
      token = vim.env.GITEA_TOKEN,
      cache_ttl = 300,
    },

    ---@type AtlasForgejoConfig
    forgejo = {
      base_url = "https://forgejo.example.com",
      token = vim.env.FORGEJO_TOKEN,
      cache_ttl = 300,
    },

    ---@type AtlasBitbucketConfig
    bitbucket = {
      user = vim.env.BITBUCKET_USER,
      token = vim.env.BITBUCKET_TOKEN,
      cache_ttl = 300, -- Set to 0 to disable caching.
    },

    ---@type AtlasAzureConfig
    azure = {
      base_url = "https://dev.azure.com/your-organization",
      token = vim.env.AZURE_DEVOPS_TOKEN, -- Leave unset to use the Azure CLI instead.
      cache_ttl = 300, -- Set to 0 to disable caching.
    },

    ---@type AtlasJiraConfig
    jira = {
      base_url = "https://your-site.atlassian.net",
      email = "you@example.com", -- Required for basic authentication only.
      token = "your_jira_api_token",
      auth_method = "basic", -- "basic" or "bearer", defaults to "basic".
      api_type = "cloud", -- either "cloud" or "server", defaults to "cloud". Cloud API is v3, server API is v2
      cache_ttl = 300, -- Set to 0 to disable caching.
    },

    ---@type AtlasLinearConfig
    linear = {
      token = vim.env.LINEAR_TOKEN,
      cache_ttl = 300, -- Set to 0 to disable caching.
    },
  },

  -- See Pulls Configuration below.
  pulls = { },

  -- See Issue Configuration below.
  issues = { },
}
```

### Authentication

- GitHub: sign in with `gh auth login`.
- GitLab: a [personal access token](https://docs.gitlab.com/ee/user/profile/personal_access_tokens.html) with the `api` scope.
- Bitbucket: your `user` and an API token.
- Azure DevOps: a [personal access token](https://learn.microsoft.com/en-us/azure/devops/organizations/accounts/use-personal-access-tokens-to-authenticate), or the Azure CLI when `token` is unset.
- Jira: an [API token](https://support.atlassian.com/atlassian-account/docs/manage-api-tokens-for-your-atlassian-account/) with your `email`, or a bearer token with `auth_method = "bearer"`.
- Gitea / Forgejo: an API token.
- Linear: a [personal API key](https://linear.app/settings/account/security).

GitHub and GitLab can also sign in through the browser with OAuth.

<details>
<summary><strong>OAuth sign-in</strong></summary>

Create your own OAuth application, Atlas ships no client id or secret:

- GitHub: an OAuth app with Device flow enabled. `gh` still has to be installed, it runs the requests.
- GitLab 17.9+: a public (non-confidential) application with the `api` scope and Device authorization grant enabled. The form asks for a redirect URI, any valid one works.

```lua
providers = {
  github = {
    auth_method = "oauth",
    oauth = { client_id = vim.env.ATLAS_GITHUB_CLIENT_ID },
  },
  gitlab = {
    auth_method = "oauth",
    oauth = { client_id = vim.env.ATLAS_GITLAB_CLIENT_ID },
  },
},
```

Then run `:Atlas auth <id>` and confirm the code in the browser. The token is stored under `stdpath("data")/atlas-oauth` with owner-only permissions and refreshes automatically when the provider allows it. `:Atlas auth` shows the status, `:Atlas auth logout <id>` deletes the token.

</details>

## Pulls

Use `:Atlas pulls [provider|.]` to browse and manage pull requests from GitHub, Bitbucket, GitLab, Azure DevOps, Gitea, and Forgejo. Sign-in is set up under [Authentication](#authentication).

### Pulls Configuration

```lua
pulls = {
  delete_notes = false, -- Delete notes after approval, merge, or decline.
  default_merge_method = "merge", -- "merge" or "squash".
  default_delete_source_branch = false,
  git_transport = "https", -- "https" or "ssh" for Atlas-managed Git remotes.

  description = {
    include_summary = true,
    include_commit_hashes = true,
    include_related = true,
    include_diffstat = false,
    -- fun(pr, done) for your own title and body: change pr.title and pr.body, then call done().
    generate = nil,
  },

  -- Replaces the built-in Conventional Comments templates.
  comment_templates = {
    insert_mode = true, -- Enter Insert mode after applying a template.
    items = {
      { label = "Suggestion", text = "suggestion: " },
      { label = "Issue", text = "issue: " },
      { label = "Nitpick", text = "nitpick: " },
    },
  },

  -- Worktrees used by `diff.lsp` and edit mode.
  -- ctx is { dir, repo_root, head_sha, pr }.
  worktree = {
    dir = nil, -- Absolute path or fun(ctx): string|nil. Defaults to the Neovim cache.
    link = {}, -- Folders symlinked from your checkout, e.g. { "node_modules", ".venv" }
    on_create = nil, -- fun(ctx, done, write), runs once per new worktree; files open after done().
    create = nil, -- fun(ctx, done), replaces `git worktree add`; call done(path) or done(nil, err).
    remove = nil, -- fun(ctx, done), replaces `git worktree remove`; required with `create`.
  },

  diff = {
    -- "auto", or a command that accepts explicit <base>...<head> Git revisions.
    open_cmd = "auto", -- CodeDiff, DiffviewOpen or AtlasDiff
    comment_display = "virtual_lines", -- "virtual_lines" or compact "virtual_text" hints.
    signs = {
      comment = "┃", -- Lines with comments or notes.
      changed = "»", -- Lines changed by other commits.
      outdated = "~", -- Lines with outdated comments.
      -- Explorer file status, highlighted with AtlasDiffAdded, AtlasDiffModified, ...
      added = "A",
      modified = "M",
      deleted = "D",
      renamed = "R",
      copied = "C",
      type_changed = "T",
      conflicted = "!",
    },
    winbar = true, -- File path breadcrumbs above the diff.
    review_panel = {
      hidden = true, -- Set false to show the review panel when a diff opens.
      height = 10,
    },

    -- AtlasDiff options; external viewers use their own configuration.
    layout = "inline", -- "inline" or "side-by-side".
    compact = true, -- Start with only changed hunks and surrounding context visible.
    lsp = {
      enabled = false, -- Language servers on the new side of the diff (AtlasDiff and CodeDiff).
    },
    explorer = {
      grouped = true, -- Group changed files by directory.
      hidden = false,
      commits = {
        hidden = true, -- false shows commits below changed files. "pr", "refs", "worktree" or a list of them hides them only there.
        height = 35, -- Height in percent of the explorer column.
      },
      position = "left", -- "left" or "right".
      width = 40,
      initial_focus = "explorer", -- "explorer" or "diff".
      preview = false, -- Show a file as soon as the explorer cursor moves onto it.
      focus_on_select = false, -- Move into the diff after selecting a file.
      ignore = { ".git/**", ".jj/**" },
    },
  },
  repo_config = {
    -- Local clones for checkout, diffs and custom actions. The current checkout is tried first.
    -- Diffs of other repositories use a clone in the cache, removed after 30 days without a review.
    paths = {
      ["*/*"] = "~/code/*/*", -- owner/repo → ~/code/owner/repo
      ["your-workspace/*"] = "~/work/*", -- your-workspace/api → ~/work/api
      ["your-workspace/atlas"] = "~/code/atlas",
      ["group/subgroup/*"] = "~/code/subgroup/*", -- group/subgroup/app → ~/code/subgroup/app
    },
    settings = {
      ["your-workspace/atlas"] = {
        readme = "README.md", -- optional, defaults to README.md
        pr_template = ".github/pull_request_template.md", -- optional, defaults to .github/pull_request_template.md
        merge_method = "squash", -- Overrides default_merge_method.
        delete_source_branch = true, -- Overrides default_delete_source_branch when merging.
      },
    },
  },
  custom_actions = {}, -- See :help atlas-custom-actions.
},
```

<a id="github"></a>

<details>
<summary><strong>GitHub</strong></summary>

[Full configuration](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/pulls/providers/github/config.lua)

```lua
pulls = {
  ---@type AtlasGitHubPullsConfig
  github = {
    ---@type AtlasGitHubViewConfig[]
    views = {
      {
        name = "My PRs",
        key = "1",
        layout = "plain", -- "compact", "grouped", or "plain"
        -- current_repo = true, -- Limit this view to the local repository.
        search = "author:@me sort:updated-desc",
      },
      {
        name = "Team",
        key = "2",
        layout = "compact",
        search = "org:your-org sort:updated-desc",
      },
      {
        name = "Repo",
        key = "3",
        layout = "grouped",
        search = "repo:your-org/your-repo",
      },
    },

    bookmarks = {
      key   = "S",      -- default
      label = "Search", -- default
      items = {
        ["Drafts"]           = "is:pr is:draft author:@me",
        ["Recently merged"]  = "is:pr is:merged author:@me sort:updated-desc",
        ["Review requested"] = "is:pr is:open review-requested:@me",
      },
    },
  },
},
```

<img alt="github" src="https://github.com/user-attachments/assets/08281971-0c9f-404f-a106-4aede061b770" />

</details>

<a id="bitbucket"></a>

<details>
<summary><strong>Bitbucket</strong></summary>

[Full configuration](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/pulls/providers/bitbucket/config.lua)

```lua
pulls = {
  ---@type AtlasBitbucketPullsConfig
  bitbucket = {
    ---@type AtlasBitbucketViewConfig[]
    views = {
      {
        name = "Me",
        key = "M",
        layout = "compact", -- "compact", "grouped", or "plain"
        -- current_repo = true, -- Remove repo:/project: targets from search when enabled.
        -- https://developer.atlassian.com/cloud/bitbucket/rest/#filter-and-sort-api-objects
        search = 'repo:your-workspace/standalone-repo project:your-workspace/CORE author.nickname = "your-name"',
      },
      {
        name = "Team",
        key = "1",
        layout = "grouped",
        search = 'project:your-workspace/TEAM destination.branch.name = "main"',
      },
    },

    bookmarks = {
      key   = "S",      -- default
      label = "Search", -- default
      items = {
        ["Atlas"] = {
          layout = "grouped",
          search = 'repo:your-workspace/atlas project:your-workspace/ATLAS title ~ "atlas"',
        },
      },
    },
  },
},
```

<img alt="bitbucket" src="https://github.com/user-attachments/assets/5803fb26-960c-40e3-b2f4-9845b2aa6643" />

</details>

<a id="gitlab"></a>

<details>
<summary><strong>GitLab</strong></summary>

[Full configuration](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/pulls/providers/gitlab/config.lua)

```lua
pulls = {
  ---@type AtlasGitLabPullsConfig
  gitlab = {
    ---@type AtlasGitLabPullsViewConfig[]
    views = {
      {
        name = "Assigned",
        key = "1",
        layout = "grouped", -- "compact", "grouped", or "plain"
        scope = "assigned_to_me",
        -- current_repo = true, -- Limit this view to the local repository.
      },
      {
        name = "Waiting for review",
        key = "3",
        scope = "reviews_for_me",
        state = "opened", -- "opened", "closed", "merged", or "all".
        review_states = { "UNREVIEWED", "REVIEW_STARTED" },
      },
      -- Single project
      {
        name = "GitLab",
        key = "G",
        project = "gitlab-org/gitlab",
        target_branch = "main",
      },
      -- Projects directly in this group
      {
        name = "GitLab Org",
        key = "O",
        group = "gitlab-org",
      },
    },

    bookmarks = {
      key   = "S",      -- default
      label = "Search", -- default
      items = {
        ["Reviewing"]    = { scope = "reviews_for_me" },
        ["Created by me"] = { scope = "created_by_me" },
      },
    },
  },
},
```

<img alt="gitlab" src="https://github.com/user-attachments/assets/7b5b840d-c67f-489f-9756-e84b0091c823" />

</details>

<a id="azure"></a>

<details>
<summary><strong>Azure DevOps</strong></summary>

[Full configuration](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/pulls/providers/azure/config.lua)

```lua
pulls = {
  ---@type AtlasAzurePullsConfig
  azure = {
    ---@type AtlasAzurePullsViewConfig[]
    views = {
      {
        name = "Reviewing",
        key = "1",
        layout = "grouped", -- "compact", "grouped", or "plain"
        project = "YourProject",
        repository = "YourRepository", -- Omit to include all repositories in the project.
        -- current_repo = true, -- Limit this view to the local repository.
        scope = "assigned_to_me",
      },
      {
        name = "Created",
        key = "2",
        project = "YourProject",
        scope = "created_by_me", -- Or "all".
        extra_params = {
          ["searchCriteria.targetRefName"] = "refs/heads/main",
        },
      },
    },
  },
},
```

<img  alt="azure-pulls" src="https://github.com/user-attachments/assets/7ec68c57-7230-40bb-81d5-a93851fbabef" />


</details>

<a id="gitea"></a>

<details>
<summary><strong>Gitea and Forgejo</strong></summary>

Full configuration: [Gitea](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/pulls/providers/forge/gitea/config.lua), [Forgejo](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/pulls/providers/forge/forgejo/config.lua)

```lua
pulls = {
  ---@type AtlasGiteaPullsConfig
  gitea = {
    draft_prefix = "WIP:",
    views = {
      { name = "Review requested", key = "1", scope = "review_requested" },
      {
        name = "Repository",
        key = "2",
        repo = "owner/repository",
        extra_params = { sort = "recentupdate" },
      },
      { name = "Current", key = "3", current_repo = true },
    },
    bookmarks = {
      key = "S",
      label = "Search",
      items = {
        ["Authentication"] = { search = "authentication" },
      },
    },
  },
  ---@type AtlasForgejoPullsConfig
  forgejo = {
    draft_prefix = "WIP:",
    views = {
      { name = "Review requested", key = "1", scope = "review_requested" },
      {
        name = "Repository",
        key = "2",
        repo = "owner/repository",
        extra_params = { sort = "recentupdate" },
      },
      { name = "Current", key = "3", current_repo = true },
    },
    bookmarks = {
      key = "S",
      label = "Search",
      items = {
        ["Authentication"] = { search = "authentication" },
      },
    },
  },
},
```

<p align="center">
  <img width="49%" alt="gitea" src="https://github.com/user-attachments/assets/630e0c30-ce59-4f78-ab32-00d82c7557bb">
  <img width="49%" alt="forgejo" src="https://github.com/user-attachments/assets/b6aa03d8-699b-4cb2-ac31-3fc9111435c8">
</p>

</details>

## Issues

Use `:Atlas issues [provider|.]` to browse and manage Jira, GitHub, GitLab, Azure DevOps, Gitea, Forgejo, and Linear issues. Sign-in is set up under [Authentication](#authentication).

### Issue Configuration

```lua
issues = {
  with_relationships = true, -- Fetch parent/subissue relationships for plain issue tree views.
  custom_actions = {}, -- See :help atlas-custom-actions.
}
```

Issue views support `plain` and `compact` layouts. Jira also supports `board`, which
groups the current page by workflow status.

<a id="jira"></a>

<details>
<summary><strong>Jira</strong></summary>

> [!IMPORTANT]
> The markdown editor for issue descriptions and comments is still experimental and may not work perfectly in all cases. You can toggle between markdown and ADF view in the overview tab to see the raw ADF content and how it translates to markdown. If you encounter any issues with the markdown editor, please open an issue with details.

[Full configuration](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/issues/providers/jira/config.lua)

```lua
issues = {
  ---@type AtlasJiraIssuesConfig
  jira = {
    ---@type AtlasJiraViewConfig[]
    views = {
      {
        name = "My Board",
        key = "M",
        layout = "board",
        jql = "project = KAN AND assignee = currentUser() ORDER BY updated DESC",
      },
      {
        name = "Team Board",
        key = "T",
        layout = "compact",
        jql = "project = KAN ORDER BY updated DESC",
      },
    },

    bookmarks = {
      key   = "J",   -- default
      label = "JQL", -- default
      items = {
        ["Backlog"]     = "project = KAN AND statusCategory != Done AND (sprint IS EMPTY OR sprint NOT IN openSprints()) ORDER BY Rank ASC",
        ["Next sprint"] = "project = KAN AND sprint in futureSprints() ORDER BY Rank ASC",
        ["My open"]     = "assignee = currentUser() AND statusCategory != Done ORDER BY updated DESC",
      },
    },

    project_config = {
      -- The Jira custom field ID used for story points. Defaults to "customfield_10016".
      story_points_field = "customfield_10016",
      -- Override issue type styles by name (lowercase).
      issue_types = {
        bug = { icon = "" },
        maintenance = { icon = "", hl_group = "AtlasTextWarning" },
        infrastructure = { icon = "󰒋", hl_group = "AtlasLogInfo" },
      },
      -- Icons for issue statuses and the transition picker; names override categories.
      status_icons = {
        new = "●",
        indeterminate = "",
        done = "",
        ["In Review"] = "",
        ["Blocked"] = "",
      },

      -- Fields and defaults per project; see "Project fields" below.
      KAN = { ... },
    },
  },
},
```

<img alt="jira" src="https://github.com/user-attachments/assets/5268d7d7-b16d-4f1d-9650-87db31bf5a2d" />

**Project fields**

Custom fields to display go under `fields` in the project's entry, keyed by Jira field ID. Replace `KAN` with your project key.

```lua
KAN = {
  fields = {
    customfield_10003 = {
      name = "Approvers", -- the field's label
      format = function(value) -- what the detail panel shows
        if type(value) ~= "table" or #value == 0 then
          return nil -- nil hides the field
        end
        return table.concat(value, ", ")
      end,
      hl_group = "AtlasChipActive",
      display = "chip", -- "chip" or "table"
    },
  },
  -- Pre-fills new issues, with values as Jira shows them.
  defaults = {
    issue_type = "Story",
    fields = {
      priority = "High",
      labels = { "backend" },
      components = { "Backend", "Frontend" },
      customfield_10050 = "Platform",
    },
  },
},
```

To find out which custom fields your project has, expand the field names of any issue: `https://your-site.atlassian.net/rest/api/3/issue/KAN-1?expand=names`. `names` maps each field ID to its name, and `fields` holds the value `format` receives.

If you came here to replace the browser with this plugin, here's a curl for you:

```sh
curl -s -u "you@example.com:your_jira_api_token" \
  "https://your-site.atlassian.net/rest/api/3/issue/KAN-1?expand=names" \
  | jq .names
```

Once you have the ID, use `jq .fields.customfield_10003` to see the value `format` receives.

On Jira Server/Data Center, use `/rest/api/2/`, and with bearer auth `-H "Authorization: Bearer your_jira_api_token"`.

</details>

<a id="github-issues"></a>

<details>
<summary><strong>GitHub Issues</strong></summary>

[Full configuration](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/issues/providers/github/config.lua)

```lua
issues = {
  ---@type AtlasGitHubIssuesConfig
  github = {
    ---@type AtlasGitHubIssuesViewConfig[]
    views = {
      {
        name = "Assigned",
        key = "1",
        layout = "plain",
        -- current_repo = true, -- Limit this view to the local repository.
        search = "assignee:@me is:open",
      },
      {
        name = "Created",
        key = "2",
        layout = "compact",
        search = "author:@me is:open",
      },
      {
        name = "Mentions",
        key = "3",
        layout = "plain",
        search = "mentions:@me is:open",
      },
    },

    bookmarks = {
      key   = "S",      -- default
      label = "Search", -- default
      items = {
        ["Bugs"]              = "is:issue is:open type:Bug",
        ["Good first issues"] = 'is:issue is:open label:"good first issue"',
        ["Recently closed"]   = "is:issue is:closed author:@me sort:updated-desc",
      },
    },
  },
},
```

<img alt="github-issue" src="https://github.com/user-attachments/assets/109b9a2a-86f2-4867-86e2-ff6a0645ca29" />

</details>

<a id="gitlab-issues"></a>

<details>
<summary><strong>GitLab Issues</strong></summary>

[Full configuration](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/issues/providers/gitlab/config.lua)

```lua
issues = {
  ---@type AtlasGitLabIssuesConfig
  gitlab = {
    ---@type AtlasGitLabIssuesViewConfig[]
    views = {
      {
        name = "Assigned",
        key = "1",
        scope = "assigned_to_me",
        state = "opened",
        -- current_repo = true, -- Limit this view to the local repository.
      },
      {
        name = "Created",
        key = "2",
        scope = "created_by_me",
        state = "opened",
      },
      {
        name = "All open",
        key = "3",
        scope = "all",
        state = "opened",
      },
    },

    bookmarks = {
      key   = "S",      -- default
      label = "Search", -- default
      items = {
        ["Closed"] = { scope = "created_by_me", state = "closed" },
      },
    },
  },
},
```

<img alt="gitlab-issue" src="https://github.com/user-attachments/assets/65fedb30-dee0-442d-afa5-46a42aeae425" />

</details>

<a id="azure-issues"></a>

<details>
<summary><strong>Azure DevOps Work Items</strong></summary>

Views use flat [WIQL queries](https://learn.microsoft.com/en-us/azure/devops/boards/queries/wiql-syntax?view=azure-devops).

Azure supports both HTML and Markdown for work-item [descriptions](https://devblogs.microsoft.com/devops/markdown-support-arrives-for-work-items/) and [comments](https://learn.microsoft.com/en-us/rest/api/azure/devops/wit/comments/get-comments?view=azure-devops-rest-7.1#commentformat). [Pandoc](https://pandoc.org) is needed to view and edit HTML as Markdown. Saving converted content switches it to Markdown permanently.

[Full configuration](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/issues/providers/azure/config.lua)

```lua
issues = {
  ---@type AtlasAzureIssuesConfig
  azure = {
    ---@type AtlasAzureIssuesViewConfig[]
    views = {
      {
        name = "Assigned",
        key = "1",
        project = "YourProject",
        -- current_repo = true, -- Use the project of the local repository instead of project.
        search = [[
          SELECT [System.Id] FROM WorkItems
          WHERE [System.TeamProject] = @project AND [System.AssignedTo] = @Me
          ORDER BY [System.ChangedDate] DESC
        ]],
      },
    },
  },
},
```

<img alt="azure-issues" src="https://github.com/user-attachments/assets/5c078ad6-6e13-49ed-b503-a9a0d139867b" />


</details>

<a id="gitea-issues"></a>

<details>
<summary><strong>Gitea and Forgejo Issues</strong></summary>

Full configuration: [Gitea](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/issues/providers/forge/gitea/config.lua), [Forgejo](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/issues/providers/forge/forgejo/config.lua)

```lua
issues = {
  ---@type AtlasGiteaIssuesConfig
  gitea = {
    views = {
      {
        name = "Assigned",
        key = "1",
        scope = "assigned",
        state = "open",
        extra_params = { milestones = "v1" },
      },
      { name = "Current", key = "2", current_repo = true, state = "open" },
    },
    bookmarks = {
      key = "S",
      label = "Search",
      items = {
        ["Bugs"] = { repo = "owner/repository", state = "open", labels = "bug" },
      },
    },
  },
  ---@type AtlasForgejoIssuesConfig
  forgejo = {
    views = {
      {
        name = "Assigned",
        key = "1",
        scope = "assigned",
        state = "open",
        extra_params = { milestones = "v1" },
      },
      { name = "Current", key = "2", current_repo = true, state = "open" },
    },
    bookmarks = {
      key = "S",
      label = "Search",
      items = {
        ["Bugs"] = { repo = "owner/repository", state = "open", labels = "bug" },
      },
    },
  },
},
```

`extra_params` passes additional query parameters to the issue endpoint.

<p align="center">
  <img width="49%" alt="gitea" src="https://github.com/user-attachments/assets/0bde10a1-0597-430b-8001-0b3792a89610" />
  <img width="49%" alt="forgejo" src="https://github.com/user-attachments/assets/92737284-c89a-4fb5-ad07-bd4976e9461e" />
</p>

</details>

<a id="linear"></a>

<details>
<summary><strong>Linear</strong></summary>

Views use Linear's [`IssueFilter`](https://linear.app/developers/filtering).

[Full configuration](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/issues/providers/linear/config.lua)

```lua
issues = {
  ---@type AtlasLinearIssuesConfig
  linear = {
    ---@type AtlasLinearIssuesViewConfig[]
    views = {
      {
        name = "Assigned",
        key = "1",
        layout = "compact",
        filter = { assignee = { isMe = { eq = true } } },
        order_by = "updatedAt", -- "createdAt" or "updatedAt"
        include_archived = false,
      },
      {
        name = "Team",
        key = "2",
        filter = { team = { key = { eq = "ENG" } } },
        -- search = "login", -- Optional text search within the filter.
      },
    },

    bookmarks = {
      key   = "S",      -- default
      label = "Search", -- default
      items = {
        ["Login"]         = "login",
        ["High priority"] = { filter = { priority = { lte = 2, neq = 0 } } },
      },
    },
  },
},
```

</details>

## Customization

<details>
<summary><strong>Statusline</strong></summary>

Atlas shows its own statusline in its windows. You can turn it off or change what it shows.

```lua
local components = require("atlas.ui.statusline.components")

ui = {
  statusline = {
    -- false keeps your own statusline, a function decides per window.
    enable = function(buf, win)
      return vim.bo[buf].filetype ~= "atlas-ui.detail"
    end,

    -- Key hints for the current buffer, handy if you're new to Atlas.
    show_hints = false,

    -- Returning nil, or leaving layout unset, keeps the default.
    layout = function(buf, win)
      return {
        components.user,
        -- ctx has win, buf, user, pr, issue, list, diff and pipeline.
        ---@param ctx AtlasStatuslineContext
        function(ctx)
          if ctx.pr then
            -- A list of parts. Plain text or one { text, hl_group } work too. nil hides it.
            return {
              { text = "#" .. ctx.pr.id, hl_group = "AtlasFooterInfo" },
              { text = ctx.pr.title },
            }
          end
        end,
        "%=", -- "%=" moves everything after it to the right.
        components.version,
        components.help,
      }
    end,
  },
},
```

</details>

<details>
<summary><strong>Highlights</strong></summary>

Atlas builds its `Atlas*` groups from your colorscheme, so it fits light and dark themes. Override any of them after `setup()`:

```lua
vim.api.nvim_set_hl(0, "AtlasTextMuted", { link = "Comment" })
vim.api.nvim_set_hl(0, "AtlasFooterInfo", { fg = "#7aa2f7", bold = true })
```

See [all highlight groups](https://github.com/emrearmagan/atlas.nvim/blob/main/lua/atlas/ui/highlights.lua).

</details>

<details>
<summary><strong>List columns</strong></summary>

Use `pulls.columns` to hide, reorder or add columns in the pull request lists. `issues.columns` works the same way and gets issues. Both get the columns of the current layout and return the ones to show.

```lua
pulls = {
  -- ctx = { layout = "compact"|"plain"|"grouped", provider = "github"|"gitlab"|..., view }
  columns = function(columns, ctx)
    columns = vim.tbl_filter(function(column)
      return column.key ~= "diff"
    end, columns)

    table.insert(columns, 2, {
      key = "branch",
      name = "Branch",
      value = function(pr)
        return pr.source.branch, "AtlasTextMuted"
      end,
    })
    return columns
  end,
}
```

</details>

## Commands

- `:Atlas` - Pick a command
- `:Atlas pulls [provider|.]` - Open a pull-request provider dashboard; `.` uses the current repository's provider
- `:Atlas issues [provider|.]` - Open an issue provider dashboard; `.` uses the current repository's provider
- `:Atlas review [pull-request-url|number|.]` - Review a pull request with the configured diff viewer; without an argument, pick one from the current repository; `.` reviews the current branch's pull request
- `:Atlas diff [ref|base...head]` - Open a Git range with the configured diff viewer; a single ref compares it with your working tree, no argument shows your uncommitted changes
- `:Atlas blame` - Open the diff of the pull request that last changed the current line, or of the commit when there is no pull request
- `:Atlas hover` - Show what Atlas has under the cursor: a note to edit, resolve or delete, or a preview of a pull request, issue or commit like `#12`, `APP-12` or a link
- `:Atlas pipelines [target|.]` - Open pipelines by branch name, PR URL or number, or build URL; `.` uses the current branch
- `:Atlas create pr` - Create a pull request from the current branch
- `:Atlas create issue [provider|.]` - Create an issue; `.` uses the current repository's provider
- `:Atlas search [provider|.]` - Search configured pull-request and issue providers; `.` searches the current repository's pull requests and issues, starting with the open ones
- `:Atlas open [target|.]` - Open a provider URL, commit URL or hash, issue key, PR/issue number, or `owner/repo#12`; `.` opens the current branch's pull request
- `:Atlas browse [repository URL|.|page] [page]` - Open the repository browser; `.` uses the current repository, a page name alone picks a repository first, and a URL to a repository page or item opens that page, e.g. `:Atlas browse . branches`, `:Atlas browse issues` or `:Atlas browse https://github.com/owner/repo/discussions`
- `:Atlas notes [target|.|add]` - Inspect notes; `.` shows the current repository's notes; `add` adds a note of your branch to the current line, or to the selected lines with `:'<,'>Atlas notes add`
- `:Atlas export notes|comments` - Copy the open notes or review comments of the open review as a Markdown list; without a review, `notes` uses the current branch
- `:Atlas quickfix` - Fill the quickfix list with the open review comments of the current branch's pull request and your open notes on the branch
- `:Atlas auth [provider|logout provider]` - Sign in to a provider with OAuth, show the current status, or delete the stored token
- `:Atlas clear [cache|notes|reviewed|stars]` - Clear all Atlas data or only cached data and cloned repositories, notes, reviewed file marks, or starred items
- `:Atlas logs` - Open the Atlas log file (on Neovim 0.13+ also `:log atlas`)
- `:Atlas console` - Open the latest command output

## Events

These `User` events fire after the corresponding cleanup or setup has completed:

- `AtlasUIClosed` for the pull request or issue dashboard.
- `AtlasDiffOpened` and `AtlasDiffClosed` for diff sessions in AtlasDiff, CodeDiff, and Diffview.
- `AtlasDiffFileChanged` when the current diff file changes in any of these viewers.

## Keymaps

Set an action to `false` to disable it, or set it to a list to add aliases.

<details>
<summary><strong>Default keymaps</strong></summary>

```lua
keymaps = {
  ui = {
    help = "g?", -- { "g?", "<leader>?" } would add aliases
    close = "q", -- false would disable it
    next_item = "j",
    previous_item = "k",
    previous_column = "h",
    next_column = "l",
    first_item = "gg",
    last_item = "G",
    select = { "<CR>", "o" },
    submit = "<C-s>", -- :wq and ZZ also submit
    delete = "dd",
    comments = {
      add = { "a", "i" },
      reply = "c",
      edit = "e",
      react = "gr",
      toggle_resolved = "x",
      apply_suggestion = "ga",
      upvote = "gu", -- GitHub discussions only.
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
  issues = {
    transition_issue = "gs",
    change_assignee = "ga",
    change_reporter = "gr",
    edit_issue = "ge",
    create_issue = "c",
  },
  editor = {
    assignees = "ga",
    labels = "gl", -- GitHub, GitLab, Gitea and Forgejo only.
    milestone = "gm", -- GitHub, GitLab, Gitea and Forgejo only.
    due_date = "gd", -- Gitea and Forgejo only.
    reporter = "gR", -- Jira only.
    reviewers = "gr", -- Pull requests only.
    base = "gb", -- Pull requests only.
    draft = "gD", -- Pull requests only.
    issue_type = "gt", -- Jira, Azure DevOps and GitHub only.
    fields = "gf", -- Jira only.
    templates = "gT",
    delete_template = "<C-d>",
    -- Uploads the image from your clipboard, or the image path under the cursor, and inserts the link.
    paste_image = "gp", -- Not supported on Bitbucket.
  },
  pulls = {
    open_diff = "gd",
    checkout = "gc",
    edit_pr = "ge",
    stack = {
      next = "]s",
      prev = "[s",
    },
    review = {
      show_details = "K", -- File/commit details.
      toggle_file_reviewed = "-",
      approve = "<leader>ga",
      request_changes = "<leader>gr",
      submit_review = "<leader>gs",
      add_task = "<leader>t",
      comment_templates = "gT",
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
    pipelines = {
      next_job = { "]j", "<Tab>" },
      previous_job = { "[j", "<S-Tab>" },
      show_history = "gH",
      toggle_raw_logs = "gL",
      toggle_auto_refresh = "gR",
      toggle_config = "gC",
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
},
```

</details>

<details>
<summary><strong>Custom keymaps</strong></summary>

You can add custom keymaps to run Atlas actions, commands, or your own Lua functions.

```lua
local actions = require("atlas.pulls.actions")

keymaps = {
  pulls = {
    custom = {
      {
        key = "gP",
        desc = "Open pipelines",
        callback = function(context, done)
          actions.run("open_pipelines", context, done)
        end,
      },
    },
  },
  issues = {
    custom = {
      {
        key = "<leader>as",
        desc = "Atlas search",
        callback = function()
          vim.cmd("Atlas search")
        end,
      },
    },
  },
}
```

</details>

## Credits

Thank you to everyone who has contributed to Atlas! ❤️

<a href="https://github.com/emrearmagan/atlas.nvim/graphs/contributors">
  <img src="https://contrib.rocks/image?columns=25&max=10000&repo=emrearmagan/atlas.nvim" alt="Atlas contributors">
</a>

## Contributing

Contributions are welcome! If you'd like to contribute, please open an [issue](https://github.com/emrearmagan/atlas.nvim/issues) or [pull request](https://github.com/emrearmagan/atlas.nvim/pulls) on GitHub. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

MIT License - see [LICENSE](LICENSE) for details.
