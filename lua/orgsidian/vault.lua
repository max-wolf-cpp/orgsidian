local M = {}

---@class orgsidian.VaultConfig
---@field marker? string Override the default vault markers.
---@field marker_type? 'directory'|'file' Defaults to directory for custom markers.
---@field find_root? fun(directory: string): string? Overrides marker discovery.
---@field require_for_org? boolean Restrict agenda and capture commands to vaults.
---@field workspaces? table<string, orgsidian.WorkspaceOptions> Vault roots and their inline overrides.

---@param opts? orgsidian.VaultConfig
function M.validate(opts)
    vim.validate("opts.vault", opts, "table", true)

    if opts == nil then
        return
    end

    vim.validate("opts.vault.marker", opts.marker, "string", true)
    vim.validate("opts.vault.marker_type", opts.marker_type, "string", true)
    vim.validate("opts.vault.find_root", opts.find_root, "function", true)
    vim.validate("opts.vault.require_for_org", opts.require_for_org, "boolean", true)
    vim.validate("opts.vault.workspaces", opts.workspaces, "table", true)

    for path, settings in pairs(opts.workspaces or {}) do
        vim.validate("vault workspace path", path, "string")
        assert(path ~= "" and not path:match("^%a[%w+.-]*://"), "Vault workspace path must name a directory")
        require("orgsidian.workspace.schema").validate(settings)
    end

    if opts.marker then
        -- stylua: ignore
        assert(
            opts.marker:match("%S")
                and opts.marker ~= "."
                and opts.marker ~= ".."
                and not opts.marker:find("[/\\]"),
            "opts.vault.marker must be a nonempty basename; use find_root for other rules"
        )
    end

    assert(
        opts.marker_type == nil or opts.marker_type == "directory" or opts.marker_type == "file",
        "opts.vault.marker_type must be 'directory' or 'file'"
    )
end

local function absolute(path)
    return vim.fs.normalize(vim.fs.abspath(path))
end

local function identity(path)
    local normalized = absolute(vim.uv.fs_realpath(path) or path)

    return vim.fn.has("win32") == 1 and normalized:lower() or normalized
end

local function contains(root, directory)
    local parent, child = identity(root), identity(directory)
    local prefix = parent:sub(-1) == "/" and parent or parent .. "/"

    return child == parent or vim.startswith(child, prefix)
end

---Find the closest vault containing a directory, without caching filesystem state.
---@param directory string
---@return string?
function M.find_root_for_dir(directory)
    vim.validate("directory", directory, "string")

    local start = absolute(directory)
    local config = require("orgsidian.config")
    local opts = config.options.vault or {}

    if opts.find_root then
        local ok, root = pcall(function()
            local found = opts.find_root(start)

            if found == nil then
                return nil
            end

            assert(type(found) == "string" and found ~= "", "find_root must return an absolute directory path or nil")

            found = vim.fs.normalize(found)

            assert(vim.fs.abspath(found) == found, "find_root must return an absolute directory path")

            local stat = vim.uv.fs_stat(found)

            assert(stat and stat.type == "directory", "find_root returned a nonexistent directory")
            assert(contains(found, start), "find_root returned a directory that does not contain the search path")

            return found
        end)

        if not ok then
            vim.notify_once("Vault resolver failed:\n" .. tostring(root), vim.log.levels.ERROR, { title = "Orgsidian" })

            return nil
        end

        return root
    end

    local current = start
    local has_workspaces = next(config.workspaces) ~= nil

    while current do
        if has_workspaces and config.workspaces[identity(current)] then
            local stat = vim.uv.fs_stat(current)

            if stat and stat.type == "directory" then
                return current
            end
        end

        if opts.marker or opts.marker_type then
            local stat = vim.uv.fs_stat(vim.fs.joinpath(current, opts.marker or ".obsidian"))

            if stat and stat.type == (opts.marker_type or "directory") then
                return current
            end
        else
            local settings = vim.uv.fs_stat(vim.fs.joinpath(current, ".orgsidian.lua"))
            local legacy = vim.uv.fs_stat(vim.fs.joinpath(current, ".obsidian"))

            if (settings and settings.type == "file") or (legacy and legacy.type == "directory") then
                return current
            end
        end

        local parent = vim.fs.dirname(current)

        if parent == current then
            break
        end

        current = parent
    end
end

---Resolve an existing directory or a file path, including unsaved named files.
---@param path string
---@return string?
function M.find_root_for_path(path)
    vim.validate("path", path, "string")

    if path == "" or path:match("^%a[%w+.-]*://") then
        return nil
    end

    path = absolute(path)

    local stat = vim.uv.fs_stat(path)
    local directory = stat and stat.type == "directory" and path or vim.fs.dirname(path)

    return M.find_root_for_dir(directory)
end

---Use the buffer's path; only unnamed normal buffers fall back to cwd.
---@param buf? integer
---@return string?
function M.find_root(buf)
    vim.validate("buf", buf, "number", true)

    buf = buf or 0

    if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
        return nil
    end

    local path = vim.api.nvim_buf_get_name(buf)

    if path == "" then
        return M.find_root_for_dir(assert(vim.uv.cwd()))
    end

    return M.find_root_for_path(path)
end

---Check a cached root using the same discovery rule as all other callers.
---@param directory string
---@return boolean
function M.is_root(directory)
    local root = M.find_root_for_dir(directory)

    return root ~= nil and identity(root) == identity(directory)
end

return M
