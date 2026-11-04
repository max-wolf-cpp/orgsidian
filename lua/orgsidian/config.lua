local M = {}

---@class orgsidian.Config

---@type orgsidian.Config
M.options = {}

---@param opts? orgsidian.Config
function M.setup(opts)
    vim.validate("opts", opts, "table", true)
    M.options = vim.deepcopy(opts or {})
end

return M
