local M = {}

---@class orgsidian.Config
---@field obsidian? obsidian.config
---@field orgmode? OrgConfigOpts

---@type orgsidian.Config
M.options = {}

---@param opts? orgsidian.Config
function M.setup(opts)
    vim.validate("opts", opts, "table", true)
    opts = opts or {}

    vim.validate("opts.obsidian", opts.obsidian, "table", true)
    vim.validate("opts.orgmode", opts.orgmode, "table", true)

    M.options = vim.deepcopy(opts)
end

return M
