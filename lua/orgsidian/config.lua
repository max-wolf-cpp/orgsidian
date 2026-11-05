local M = {}

---@class orgsidian.Config
---@field obsidian? obsidian.config
---@field orgmode? OrgConfigOpts
---@field plugins? orgsidian.Plugin[]
---@field vault? orgsidian.VaultConfig
---@field navigation? orgsidian.NavigationConfig
---@field ui? orgsidian.UIOptions
---@field formatter? orgsidian.FormatterOptions
---@field visual? orgsidian.VisualOptions

---@type orgsidian.Config
M.options = {}

---@param opts? orgsidian.Config
function M.setup(opts)
    vim.validate("opts", opts, "table", true)
    opts = opts or {}

    vim.validate("opts.obsidian", opts.obsidian, "table", true)
    vim.validate("opts.orgmode", opts.orgmode, "table", true)

    require("orgsidian.plugins").validate(opts.plugins)
    require("orgsidian.vault").validate(opts.vault)
    require("orgsidian.navigation").validate(opts.navigation)
    require("orgsidian.ui.options").validate(opts.ui)
    require("orgsidian.formatter").validate(opts.formatter)
    require("orgsidian.visual.options").validate(opts.visual)

    M.options = vim.deepcopy(opts)
end

return M
