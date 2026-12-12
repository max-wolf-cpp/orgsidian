local M = {}

---@class orgsidian.SyncOptions
---@field enabled? boolean
---@field repo? string
---@field branch? string
---@field commit_message? string

---@class orgsidian.WorkspaceOptions
---@field name? string
---@field obsidian? obsidian.config
---@field orgmode? OrgConfigOpts
---@field formatter? orgsidian.FormatterOptions
---@field sync? orgsidian.SyncOptions

local fields = {
    name = true,
    obsidian = true,
    orgmode = true,
    formatter = true,
    sync = true,
}

local function acyclic(value, ancestors)
    if type(value) ~= "table" then
        return
    end

    assert(not ancestors[value], "Vault settings must not contain cyclic tables")
    ancestors[value] = true

    for key, child in pairs(value) do
        acyclic(key, ancestors)
        acyclic(child, ancestors)
    end

    ancestors[value] = nil
end

---@param options orgsidian.WorkspaceOptions
function M.validate(options)
    assert(type(options) == "table", ".orgsidian.lua must return a settings table")

    for name in pairs(options) do
        assert(fields[name], "Unsupported vault setting: " .. tostring(name))
    end

    acyclic(options, {})
    vim.validate("vault name", options.name, "string", true)

    if options.name then
        assert(options.name:match("%S"), "Vault name must not be empty")
    end

    -- Reuse public section validation without replacing global setup options.
    require("orgsidian.config").validate({
        obsidian = options.obsidian,
        orgmode = options.orgmode,
        formatter = options.formatter,
        sync = options.sync,
    })

    assert(not options.obsidian or options.obsidian.workspaces == nil, "Vault settings cannot redefine workspaces")
    assert(not options.obsidian or options.obsidian.dir == nil, "Vault settings cannot redefine the vault directory")

    local org = options.orgmode or {}
    vim.validate("org_agenda_files", org.org_agenda_files, { "string", "table" }, true)
    vim.validate("org_default_notes_file", org.org_default_notes_file, "string", true)
    vim.validate("org_capture_templates", org.org_capture_templates, "table", true)
    vim.validate("org_tags_column", org.org_tags_column, "number", true)

    if type(org.org_agenda_files) == "table" then
        assert(vim.islist(org.org_agenda_files), "org_agenda_files must be a list of paths")

        for _, path in ipairs(org.org_agenda_files) do
            vim.validate("agenda path", path, "string")
        end
    end

    for _, template in pairs(org.org_capture_templates or {}) do
        if type(template) == "table" then
            vim.validate("capture target", template.target, "string", true)
        end
    end
end

---@param options? orgsidian.SyncOptions
function M.validate_sync(options)
    vim.validate("sync", options, "table", true)

    if not options then
        return
    end

    vim.validate("sync.enabled", options.enabled, "boolean", true)

    for _, name in ipairs({ "repo", "branch", "commit_message" }) do
        vim.validate("sync." .. name, options[name], "string", true)
    end
end

return M
