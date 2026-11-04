local M = {}

---Configure Orgsidian. Integrations are not implemented yet.
---@param opts? orgsidian.Config
function M.setup(opts)
    require("orgsidian.config").setup(opts)
end

return M
