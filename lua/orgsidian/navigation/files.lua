local M = {}

---Use a host-provided workspace controller when present. Otherwise discover
---Org files independently of the user's agenda, limited to this vault.
---@param buf integer
---@param root string
---@return OrgFiles
function M.get(buf, root)
    local options = require("orgsidian.config").options.navigation or {}

    if options.org_files then
        local files = options.org_files(buf, root)
        files:load_sync(true)

        return files
    end

    -- A fresh service also drops removed/renamed files from ID searches.
    local files = require("orgmode.files"):new({ paths = { vim.fs.joinpath(root, "**/*.org") } })
    local discover = files._discover_files

    files._discover_files = function(self)
        return discover(self):next(function(filenames)
            self._path_cache = vim.tbl_filter(function(filename)
                return require("orgsidian.paths").in_vault(filename, root)
            end, filenames)

            return self._path_cache
        end)
    end

    files:load_sync(true)

    return files
end

return M
