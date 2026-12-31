local json = require("atlas.core.json")
local references = require("atlas.completion.references")

local M = {}

---@param raw table Issue or pull request from the repository issue list.
---@return string
local function icon_name(raw)
	local pull = json.nilify(raw.pull_request)
	if not pull then
		return raw.state == "closed" and "success" or "issue"
	end
	if pull.merged == true then
		return "merged_pr"
	end
	if raw.state == "closed" then
		return "declined_pr"
	end
	return pull.draft == true and "draft_pr" or "pr"
end

---@param values table[]
---@param domain "issues"|"pulls"
---@return AtlasCompletionItem[]
local function to_items(values, domain)
	local icons = require("atlas.ui.shared.icons")
	local items = {}
	for _, value in ipairs(values) do
		if (json.nilify(value.pull_request) ~= nil) == (domain == "pulls") then
			local reference = "#" .. value.number
			local title = tostring(value.title or "")
			local glyph, icon_hl = icons.get(icon_name(value))
			items[#items + 1] = {
				label = reference .. " " .. title,
				icon = glyph,
				icon_hl = icon_hl,
				insert_text = reference,
				filter_text = value.number .. " " .. title,
			}
		end
	end
	return items
end

---@param service ForgeService
---@param endpoint string A list of issues, or a single issue or pull request.
---@param domain "issues"|"pulls"
---@param repository string
---@param done fun(items: AtlasCompletionItem[]|nil, err: string|nil)
local function fetch(service, endpoint, domain, repository, done)
	return service.request("GET", endpoint, nil, function(raw, err)
		if err then
			done(nil, err)
			return
		end

		raw = json.safe_table(raw)
		done(to_items(raw.number and { raw } or raw, domain), nil)
	end, { action = "Complete " .. domain, repo = repository })
end

---@param service ForgeService
---@param domain "issues"|"pulls"
---@return AtlasCompletionSource
function M.new(service, domain)
	return {
		triggers = { "#" },
		complete = function(context, query, done, request)
			local repository = context.repository or (context.pr and context.pr.repo_full_name)
			if not repository and context.issue then
				repository = context.issue.key:match("^(.-)#%d+$")
			end
			local owner, repo = tostring(repository or ""):match("^([^/]+)/([^/]+)$")
			if not owner then
				done(nil, service.name .. " reference completion requires a repository")
				return nil
			end

			local endpoint = string.format("/repos/%s/%s/issues", service.url_encode(owner), service.url_encode(repo))
			return references.complete({
				cache = service,
				key = table.concat({ service.id, service.base_url(), "completion", domain, repository }, ":"),
				recent = function(fetched)
					local params = { state = "all", type = domain, limit = 50 }
					return fetch(service, endpoint .. service.query(params), domain, repository, fetched)
				end,
				find = function(text)
					if text:match("^%d+$") then
						return function(fetched)
							return fetch(service, endpoint .. "/" .. text, domain, repository, fetched)
						end
					end

					local params = { state = "all", type = domain, limit = 20, q = text }
					return function(fetched)
						return fetch(service, endpoint .. service.query(params), domain, repository, fetched)
					end
				end,
			}, query, done, request)
		end,
	}
end

return M
