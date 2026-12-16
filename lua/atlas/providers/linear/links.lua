local M = {}

local json = require("atlas.core.json")
local request_scope = require("atlas.core.requests")
local service = require("atlas.providers.linear.client")

local ISSUE = "identifier title url"

local LINKS_QUERY = [[
query IssueLinks($id: String!) {
  issue(id: $id) {
    parent { ]] .. ISSUE .. [[ }
    children(first: 100) { nodes { ]] .. ISSUE .. [[ } }
    relations(first: 100) { nodes { type relatedIssue { ]] .. ISSUE .. [[ } } }
    inverseRelations(first: 100) { nodes { type issue { ]] .. ISSUE .. [[ } } }
    attachments(first: 100) { nodes { url title } }
  }
}
]]

-- Relations are stored once, from the issue that holds them; the other side reads them inverted.
---@type table<string, { outward: AtlasRelationship, inward: AtlasRelationship }>
local relationships = {
	blocks = { outward = "blocks", inward = "blocked by" },
	duplicate = { outward = "duplicates", inward = "duplicated by" },
	related = { outward = "relates to", inward = "relates to" },
	similar = { outward = "similar to", inward = "similar to" },
}

---@param links AtlasLink[]
---@param raw table|nil
---@param relationship AtlasRelationship
local function append_issue(links, raw, relationship)
	raw = json.safe_table(raw)
	local url = json.safe_str(raw.url)
	if url then
		table.insert(links, {
			url = url,
			key = json.safe_str(raw.identifier),
			title = json.safe_str(raw.title),
			relationship = relationship,
		})
	end
end

---@param url string
---@return string
local function attachment_key(url)
	local target = require("atlas.providers").resolve(url)
	if not target or target.entity == "repo" then
		return url
	end
	local marker = target.provider == "gitlab" and target.entity == "pr" and "!" or "#"
	return target.repo_full_name and string.format("%s%s%s", target.repo_full_name, marker, target.id)
		or tostring(target.id)
end

---@param raw table
---@return AtlasLink[]
function M.to_links(raw)
	local links = {}
	append_issue(links, raw.parent, "parent")
	for _, child in ipairs(json.safe_table(json.safe_table(raw.children).nodes)) do
		append_issue(links, child, "sub-issue")
	end
	for _, relation in ipairs(json.safe_table(json.safe_table(raw.relations).nodes)) do
		local kind = relationships[relation.type]
		append_issue(links, relation.relatedIssue, kind and kind.outward or "relates to")
	end
	for _, relation in ipairs(json.safe_table(json.safe_table(raw.inverseRelations).nodes)) do
		local kind = relationships[relation.type]
		append_issue(links, relation.issue, kind and kind.inward or "relates to")
	end
	for _, attachment in ipairs(json.safe_table(json.safe_table(raw.attachments).nodes)) do
		local url = json.safe_str(attachment.url)
		if url and url:match("^https?://") then
			table.insert(links, {
				url = url,
				key = attachment_key(url),
				title = json.safe_str(attachment.title),
				relationship = "linked",
			})
		end
	end
	return links
end

---@param _ "pr"|"issue"
---@param issue Issue
---@param opts { force_refresh?: boolean }|nil
---@param on_done fun(links: AtlasLink[]|nil, err: string|nil)
---@return { cancel: fun() }|nil
function M.fetch(_, issue, opts, on_done)
	-- Inside the "linear:issue" prefix, so issue mutations drop it too.
	local cache_key = "linear:issue:" .. issue.key .. ":links"
	if not (opts or {}).force_refresh then
		local cached, found = service.get_cache(cache_key)
		if found then
			on_done(cached, nil)
			return nil
		end
	end

	local scope = request_scope.new()
	scope.run(function(done)
		return service.graphql(
			LINKS_QUERY,
			{ id = issue.key },
			done,
			{ action = "Fetch issue links", issue_key = issue.key }
		)
	end, function(data, err)
		if not data then
			on_done(nil, err)
			return
		end
		local raw = json.nilify(data.issue)
		if type(raw) ~= "table" then
			on_done(nil, "Linear issue not found: " .. issue.key)
			return
		end
		local links = M.to_links(raw)
		service.set_cache(cache_key, links)
		on_done(links, nil)
	end)
	return scope
end

return M
