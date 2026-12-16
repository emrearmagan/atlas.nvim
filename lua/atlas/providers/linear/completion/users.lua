local client = require("atlas.providers.linear.client")
local json = require("atlas.core.json")
local users = require("atlas.providers.linear.users")

-- shortcut: one page of 250 users (Linear's page maximum); page through `users` for bigger workspaces.
local QUERY = "query AtlasLinearMentionUsers { users(first: 250) { nodes { id name displayName } } }"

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

	complete = function(_, _, done)
		local cache_key = "linear:completion:users"
		local cached, hit = client.get_cache(cache_key)
		if hit then
			done(cached, nil)
			return nil
		end

		return client.graphql(QUERY, nil, function(data, err)
			if err then
				done(nil, err)
				return
			end
			---@type AtlasCompletionItem[]
			local items = {}
			for _, raw in ipairs(json.safe_table(json.safe_table(json.safe_table(data).users).nodes)) do
				local user = users.to_user(raw)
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
			client.set_cache(cache_key, items)
			done(items, nil)
		end, { action = "Fetch mentionable users" })
	end,
}
