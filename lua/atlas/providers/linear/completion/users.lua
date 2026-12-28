local client = require("atlas.providers.linear.client")
local json = require("atlas.core.json")
local search = require("atlas.completion.search")
local mapper = require("atlas.providers.linear.mapper")

local PAGE = 50
local QUERY = [[
query AtlasLinearMentionUsers($filter: UserFilter, $first: Int!) {
  users(filter: $filter, first: $first) { nodes { id name displayName } }
}
]]

---@param user AtlasUser
---@return string|nil
local function format_mention(user)
	if user.username and user.username ~= "" then
		return "@" .. user.username
	end
end

---@type AtlasCompletionSource
return {
	triggers = { "@" },
	format_mention = format_mention,

	complete = function(_, query, done, request)
		return search.users({
			cache = client,
			key = "linear:completion:users",
			fetch = function(search_query)
				local filter = search_query ~= ""
						and {
							["or"] = {
								{ name = { containsIgnoreCase = search_query } },
								{ displayName = { containsIgnoreCase = search_query } },
							},
						}
					or nil
				return function(fetched)
					return client.graphql(QUERY, { filter = filter, first = PAGE }, function(data, err)
						if err then
							fetched(nil, err)
							return
						end
						local nodes = json.safe_table(json.safe_table(json.safe_table(data).users).nodes)
						---@type AtlasCompletionItem[]
						local items = {}
						for _, raw in ipairs(nodes) do
							local user = mapper.to_user(raw)
							local mention = user and format_mention(user)
							if user and mention then
								items[#items + 1] = {
									label = "@" .. user.name,
									insert_text = mention,
									filter_text = user.name .. " " .. user.username,
									detail = user.username,
								}
							end
						end
						fetched({ items = items, complete = #nodes < PAGE }, nil)
					end, { action = "Fetch mentionable users" })
				end
			end,
		}, query, done, request)
	end,
}
