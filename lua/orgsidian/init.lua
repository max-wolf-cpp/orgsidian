local M = {}

---Configure Orgsidian and check its required plugins. Integrations follow later.
---@param opts? orgsidian.Config
---@return boolean ready
function M.setup(opts)
    require("orgsidian.config").setup(opts)

    local available, message = require("orgsidian.dependencies").check()
    if not available then
        vim.notify(message, vim.log.levels.ERROR, { title = "Orgsidian" })
        return false
    end

    return true
end

return M
