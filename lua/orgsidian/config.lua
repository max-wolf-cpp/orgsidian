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
---@field sync? orgsidian.SyncOptions

---@type orgsidian.Config
M.options = {}
M.workspaces = {}

---@param opts? orgsidian.Config
function M.validate(opts)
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
    require("orgsidian.workspace.schema").validate_sync(opts.sync)
end

---@param opts? orgsidian.Config
function M.setup(opts)
    M.validate(opts)
    local options = vim.deepcopy(opts or {})
    local workspaces = {}

    for path, settings in pairs(options.vault and options.vault.workspaces or {}) do
        local key = require("orgsidian.paths").canonical(vim.fs.abspath(path))
        assert(workspaces[key] == nil, "Duplicate vault workspace: " .. path)
        workspaces[key] = settings
    end

    M.options, M.workspaces = options, workspaces
end

---Resolve settings for a specific buffer without switching the active vault.
---@param buf? integer
---@return orgsidian.Config
---@return string? error
function M.for_buffer(buf)
    local workspace, err = require("orgsidian.workspace").for_buffer(buf)

    return workspace and workspace.options or vim.deepcopy(M.options), err
end

return M
