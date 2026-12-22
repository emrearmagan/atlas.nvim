local M = {}

local config = require("atlas.config")
local notify = require("atlas.core.notify")
local highlights = require("atlas.ui.highlights")
local request_scope = require("atlas.core.requests")

local requests = request_scope.new()

vim.api.nvim_create_autocmd("User", {
	group = vim.api.nvim_create_augroup("AtlasPendingOpen", { clear = true }),
	pattern = "AtlasUIClosed",
	callback = function()
		requests.cancel()
		requests = request_scope.new()
	end,
})

---@param opts AtlasConfig|nil
function M.setup(opts)
	config.setup(opts)
	highlights.setup()
	require("atlas.integrations").setup()

	vim.api.nvim_create_autocmd("ColorScheme", {
		group = vim.api.nvim_create_augroup("AtlasHighlights", { clear = true }),
		callback = highlights.setup,
	})

	require("atlas.commands").setup()
	if config.options.buffer.notes then
		require("atlas.buffer").setup()
	end
end

---@param domain "pulls"|"issues"
---@return string[]
local function configured_provider_ids(domain)
	return vim.tbl_map(function(provider)
		return provider.id
	end, require("atlas.providers").configured(domain))
end

---@param domain "pulls"|"issues"
---@param id string
---@return PullsProvider|IssuesProvider|nil
local function load_provider(domain, id)
	local providers = require("atlas.providers")
	if providers.domain(id, domain) == nil then
		notify.error(string.format("Unknown %s provider: %s", domain, id), { vim_notify = true })
		return nil
	end
	if config.provider_options(id) == nil then
		notify.error(string.format("%s provider not configured: %s", domain, id), { vim_notify = true })
		return nil
	end
	return providers.load(id, domain)
end

---@param domain "pulls"|"issues"
---@param id string
---@param opts { initial_view: table|nil }|nil
local function open_with_provider(domain, id, opts)
	local provider = load_provider(domain, id)
	if provider == nil then
		return
	end

	if domain == "pulls" then
		---@cast provider PullsProvider
		require("atlas.pulls").open(provider, opts)
	else
		---@cast provider IssuesProvider
		require("atlas.issues").open(provider, opts)
	end
end

---@param domain "pulls"|"issues"
---@param provider_id string|nil
---@param opts { initial_view: table|nil }|nil
function M.open(domain, provider_id, opts)
	requests.cancel()
	requests = request_scope.new()
	require("atlas.core.logger").loginfo("Atlas open requested", { domain = domain, provider_id = provider_id })

	if provider_id ~= nil and provider_id ~= "" then
		open_with_provider(domain, provider_id, opts)
		return
	end

	local ids = configured_provider_ids(domain)
	if #ids == 0 then
		notify.error(string.format("No %s providers configured", domain), { vim_notify = true })
		return
	end
	if #ids == 1 then
		open_with_provider(domain, ids[1], opts)
		return
	end

	requests.run(function(done)
		require("atlas.ui.picker").select({
			title = "Select provider:",
			items = ids,
			format_item = function(id)
				local provider = require("atlas.providers")[id]
				return provider and provider.name or id
			end,
			on_select = done,
		})
	end, function(choice)
		if choice then
			open_with_provider(domain, choice, opts)
		end
	end)
end

return M
