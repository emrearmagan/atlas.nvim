local M = {}
local keymaps = require("atlas.core.keymaps")
local logger = require("atlas.core.logger")
local requests = require("atlas.core.requests")
local shared = require("atlas.completion.sources")

local CompletionItemKind = vim.lsp.protocol.CompletionItemKind

---@type table<string, integer>
local kinds = { issues = CompletionItemKind.Reference, pulls = CompletionItemKind.Reference }

---@class AtlasCompletionContext
---@field provider AtlasProviderId
---@field repository string|nil
---@field project string|nil
---@field pr PullRequestRef|nil
---@field issue IssueRef|nil

---@class AtlasCompletionItem
---@field label string
---@field icon string|nil
---@field icon_hl string|nil
---@field insert_text string
---@field filter_text string|nil
---@field detail string|nil

---@class AtlasCompletionSource
---@field triggers string[]
---@field format_mention? fun(user: AtlasUser): string|nil
---@field complete fun(context: AtlasCompletionContext, query: string, done: fun(items: AtlasCompletionItem[]|nil, err: string|nil)): { cancel: fun() }|nil

---@class AtlasNamedCompletionSource
---@field name string
---@field source AtlasCompletionSource

---@class AtlasCompletionBuffer
---@field context AtlasCompletionContext
---@field sources AtlasNamedCompletionSource[]
---@field enabled (fun(row: integer): boolean)|nil

---@class AtlasCompletionMatch
---@field name string
---@field source AtlasCompletionSource
---@field trigger string
---@field start integer
---@field query string

---@param before string
---@param triggers string[]
---@return integer|nil start, string|nil query, string|nil trigger
function M.match_trigger(before, triggers)
	for _, trigger in ipairs(triggers) do
		local start = before:match(".*()" .. vim.pesc(trigger) .. "[%w_.%-\128-\255]*$")
		if start and (start == 1 or before:sub(start - 1, start - 1):match("[%s(%[{]")) then
			return start - 1, before:sub(start + #trigger), trigger
		end
	end
end

---@param provider_id AtlasProviderId
---@return table<string, AtlasCompletionSource>
local function available(provider_id)
	local provider = require("atlas.providers")[provider_id]
	local own = provider and provider.capabilities and provider.capabilities.completion or {}
	return vim.tbl_extend("force", shared, own)
end

---@param context AtlasCompletionContext
---@param names string[]|nil
---@return AtlasNamedCompletionSource[]
function M.sources(context, names)
	local all = available(context.provider)
	if not names then
		names = vim.tbl_keys(all)
		table.sort(names)
	end
	local result = {}
	for _, name in ipairs(names) do
		if all[name] then
			result[#result + 1] = { name = name, source = all[name] }
		end
	end
	return result
end

---@return string[]
function M.trigger_characters()
	local seen, result = {}, {}
	local function add(sources)
		for _, source in pairs(sources or {}) do
			for _, trigger in ipairs(source.triggers) do
				if not seen[trigger] then
					seen[trigger] = true
					result[#result + 1] = trigger
				end
			end
		end
	end
	add(shared)
	for _, provider in ipairs(require("atlas.providers").list()) do
		add(provider.capabilities and provider.capabilities.completion)
	end
	table.sort(result)
	return result
end

---@param sources AtlasNamedCompletionSource[]
---@param before string
---@return AtlasCompletionMatch[]
function M.matches(sources, before)
	local matches = {}
	for _, entry in ipairs(sources) do
		local start, query, trigger = M.match_trigger(before, entry.source.triggers)
		if start and (#matches == 0 or start == matches[1].start) then
			matches[#matches + 1] = {
				name = entry.name,
				source = entry.source,
				trigger = trigger,
				start = start,
				query = query,
			}
		end
	end
	return matches
end

---@param matches AtlasCompletionMatch[]
---@param results table<string, AtlasCompletionItem[]>
---@param row integer
---@param col integer
---@return lsp.CompletionList
function M.list(matches, results, row, col)
	local items = {}
	for index, match in ipairs(matches) do
		for _, item in ipairs(results[tostring(index)] or {}) do
			local filter = item.filter_text or item.insert_text
			if filter:sub(1, #match.trigger) ~= match.trigger then
				filter = match.trigger .. filter
			end
			items[#items + 1] = {
				label = item.label,
				-- Extra keys from blink.cmp's item format, which other completion sources reuse for the kind column.
				kind_icon = item.icon,
				kind_hl = item.icon_hl,
				-- nvim-cmp reads its own per-item kind overrides from this table.
				cmp = item.icon and { kind_text = item.icon, kind_hl_group = item.icon_hl } or nil,
				labelDetails = item.detail and { description = item.detail } or nil,
				kind = kinds[match.name] or CompletionItemKind.Text,
				detail = item.detail,
				filterText = filter,
				sortText = string.format("%05d", #items + 1),
				textEdit = {
					range = {
						start = { line = row, character = match.start },
						["end"] = { line = row, character = col },
					},
					newText = item.insert_text,
				},
			}
		end
	end
	-- Native completion only filters by filterText when it asks again on every key.
	return { isIncomplete = true, items = items }
end

---@param params lsp.CompletionParams
---@param done fun(err: lsp.ResponseError|nil, result: lsp.CompletionList)
---@return AtlasRequestScope|nil
function M.handle(params, done)
	local empty = { isIncomplete = false, items = {} }
	local buf, data = require("atlas.lsp").buffer(params.textDocument.uri)
	local state = data and data.completion
	local row, col = params.position.line, params.position.character
	if not buf or not state or state.enabled and not state.enabled(row + 1) then
		done(nil, empty)
		return nil
	end

	local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
	local matches = M.matches(state.sources, line:sub(1, col))
	if #matches == 0 then
		done(nil, empty)
		return nil
	end

	local starts = {}
	for index, match in ipairs(matches) do
		starts[tostring(index)] = function(callback)
			return match.source.complete(state.context, match.query, callback)
		end
	end
	local scope = requests.new()
	scope.all(starts, function(results, errors)
		for key, err in pairs(errors) do
			logger.logwarn("Completion source failed", { source = matches[tonumber(key)].name, error = err })
		end
		done(nil, M.list(matches, results, row, col))
	end)
	return scope
end

---@param state AtlasCompletionBuffer
---@return AtlasRequestScope
local function prefetch(state)
	local scope = requests.new()
	for _, entry in ipairs(state.sources) do
		scope.run(function(callback)
			return entry.source.complete(state.context, "", callback)
		end, function() end)
	end
	return scope
end

---@return boolean
local function has_engine()
	return package.loaded["blink.cmp"] ~= nil
		or package.loaded["cmp"] ~= nil
		or package.loaded["mini.completion"] ~= nil
end

---@param buf integer
local function native_fallback(buf)
	vim.api.nvim_create_autocmd("InsertEnter", {
		group = vim.api.nvim_create_augroup("AtlasCompletion" .. buf, { clear = true }),
		buffer = buf,
		once = true,
		callback = function()
			-- Completion plugins are often lazy-loaded on InsertEnter.
			vim.schedule(function()
				local native = require("atlas.config").options.ui.completion.native
				if not vim.api.nvim_buf_is_valid(buf) or native == false or native ~= true and has_engine() then
					return
				end
				local client = vim.lsp.get_clients({ bufnr = buf, name = require("atlas.lsp").name })[1]
				if not client then
					return
				end
				vim.bo[buf].completeopt = "menu,menuone,noselect,fuzzy"
				vim.lsp.completion.enable(true, client.id, buf, {
					autotrigger = true,
					convert = function(item)
						return {
							word = item.textEdit and item.textEdit.newText,
							kind = item.kind_icon,
							kind_hlgroup = item.kind_hl,
						}
					end,
				})
				local keymap = keymaps.resolve("editor.complete")
				for _, key in ipairs(keymap and keymap.key or {}) do
					vim.keymap.set("i", key, vim.lsp.completion.get, { buffer = buf, desc = keymap.desc })
				end
			end)
		end,
	})
end

---@param provider IssuesProvider|PullsProvider
---@param user AtlasUser|nil
---@return string|nil
function M.format_mention(provider, user)
	if not user then
		return nil
	end

	local sources = provider.shared.completion
	local users = sources and sources.users
	if users and users.format_mention then
		return users.format_mention(user)
	end

	if user.username and user.username ~= "" then
		return "@" .. user.username
	end
end

---@param buf integer
---@param opts { context: AtlasCompletionContext, sources?: string[], enabled?: fun(row: integer): boolean }
function M.attach(buf, opts)
	local sources = M.sources(opts.context, opts.sources)
	if #sources == 0 then
		return
	end

	---@type AtlasCompletionBuffer
	local state = { context = opts.context, sources = sources, enabled = opts.enabled }
	local pending = prefetch(state)
	require("atlas.lsp").attach(buf, { completion = state, on_detach = pending.cancel })
	native_fallback(buf)
end

return M
