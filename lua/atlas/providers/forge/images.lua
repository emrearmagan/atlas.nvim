local http = require("atlas.core.http")

local M = {}

---@param service ForgeService
---@return AtlasImagesCapability
function M.new(service)
	return {
		download = function(url, _ref, on_done)
			local own = url:sub(1, #service.base_url() + 1) == service.base_url() .. "/"
			return http.download(url, own and { Authorization = service.headers().Authorization } or {}, on_done)
		end,
		upload = function(path, opts, on_done)
			-- Pull requests are issues here, so both upload to the issue's assets.
			local repository, index = (opts.issue and opts.issue.key or ""):match("^(.-)#(%d+)$")
			if opts.pr then
				repository, index = opts.pr.repo_full_name, tostring(opts.pr.id)
			end
			if not index then
				on_done(nil, "Images can only be added to existing issues and pull requests")
				return nil
			end

			local endpoint = string.format("/repos/%s/issues/%s/assets", repository, index)
			return service.request("POST", endpoint, nil, function(result, err)
				on_done(result and result.browser_download_url, err)
			end, { action = "Upload image", repo = repository }, { file = path })
		end,
	}
end

return M
