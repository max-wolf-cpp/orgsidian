local M = {}
local merge = require("orgsidian.workspace.merge")
local schema = require("orgsidian.workspace.schema")
local cache = {}

---@alias orgsidian.WorkspaceStatus "loaded"|"missing"|"untrusted"|"fallback"|"error"|"loading"

---@class orgsidian.WorkspaceContext
---@field root string Absolute vault directory.
---@field config_path string Absolute .orgsidian.lua path.
---@field name string
---@field options orgsidian.Config Global baseline plus accepted local settings.
---@field overrides orgsidian.WorkspaceOptions Inline and file settings before merging with globals.
---@field status orgsidian.WorkspaceStatus
---@field error? string

local function directory(root)
    vim.validate("root", root, "string")

    assert(root ~= "" and not root:match("^%a[%w+.-]*://"), "root must be a directory path")

    local absolute = vim.fs.normalize(vim.fs.abspath(root))
    local stat = vim.uv.fs_stat(absolute)

    assert(stat and stat.type == "directory", "root must be an existing directory")

    return vim.fs.normalize(vim.uv.fs_realpath(absolute) or absolute)
end

local function fingerprint(path, stat, code)
    if not stat then
        return code or "missing"
    end

    return table.concat({
        require("orgsidian.paths").canonical(path),
        stat.type,
        stat.size,
        stat.mtime.sec,
        stat.mtime.nsec,
        stat.ctime.sec,
        stat.ctime.nsec,
        stat.ino or 0,
    }, ":")
end

local function context(root, entry)
    local config = require("orgsidian.config")
    local inline = config.workspaces[require("orgsidian.paths").canonical(root)] or {}
    local from_file = entry.status == "untrusted" and {} or (entry.accepted or {})
    local overrides = merge.options(inline, from_file)
    local name = overrides.name or vim.fs.basename(root)
    overrides.name = nil

    return {
        root = root,
        config_path = vim.fs.joinpath(root, ".orgsidian.lua"),
        name = name,
        options = merge.options(config.options, overrides),
        overrides = overrides,
        status = entry.loading and "loading" or entry.status,
        error = not entry.loading and entry.error or nil,
    }
end

local function failed(entry, path, reason)
    entry.status = entry.accepted and "fallback" or "error"
    entry.error = "Cannot load vault settings:\n" .. path .. "\n\n" .. tostring(reason)
    vim.notify(entry.error, vim.log.levels.ERROR, { title = "Orgsidian" })
end

local function keep_trust_view(source, path)
    local view = vim.api.nvim_get_current_win()
    if view == source then
        return
    end

    local buf = vim.api.nvim_win_get_buf(view)
    local canonical = require("orgsidian.paths").canonical
    if canonical(vim.api.nvim_buf_get_name(buf)) ~= canonical(path) then
        return
    end

    -- File detection can return focus to the source after secure.read opens View.
    vim.schedule(function()
        if
            vim.api.nvim_get_current_win() == source
            and vim.api.nvim_win_is_valid(view)
            and vim.api.nvim_win_get_buf(view) == buf
        then
            vim.api.nvim_set_current_win(view)
        end
    end)
end

local function read(root, entry, stat, reason, code)
    local path = vim.fs.joinpath(root, ".orgsidian.lua")

    if not stat and code == "ENOENT" then
        entry.accepted = nil
        entry.status = "missing"
        entry.error = nil

        return
    end

    if not stat or stat.type ~= "file" then
        failed(entry, path, reason or ".orgsidian.lua must be a file")

        return
    end

    local source = vim.api.nvim_get_current_win()
    local trusted, contents = pcall(vim.secure.read, path)

    if not trusted then
        failed(entry, path, contents)

        return
    end

    if contents == nil then
        -- A refusal must not use local functions from an earlier trusted version.
        entry.accepted = nil
        entry.status = "untrusted"
        entry.error = nil
        keep_trust_view(source, path)

        return
    end

    if type(contents) ~= "string" then
        failed(entry, path, "The trusted configuration did not return file contents")

        return
    end

    -- Execute the exact bytes approved by secure.read, without reading the file
    -- again through dofile/loadfile. The source name retains useful line errors.
    contents = contents:gsub("^\239\187\191", "")
    -- LuaJIT extends Lua 5.1 load with this text-only signature.
    -- selene: allow(incorrect_standard_library_use)
    local chunk, compile_error = load(contents, "@" .. path, "t")

    if not chunk then
        failed(entry, path, compile_error)

        return
    end

    local ok, result = pcall(function()
        local options = chunk({ root = root, config_path = path })
        schema.validate(options)

        return vim.deepcopy(options)
    end)

    if not ok then
        failed(entry, path, result)

        return
    end

    entry.accepted = result
    entry.status = "loaded"
    entry.error = nil
end

local function load_root(root, force)
    root = directory(root)

    local key = require("orgsidian.paths").canonical(root)
    local path = vim.fs.joinpath(root, ".orgsidian.lua")
    local stat, reason, code = vim.uv.fs_stat(path)
    local stamp = fingerprint(path, stat, code)
    local entry = cache[key] or {}
    cache[key] = entry

    -- Trust's view action and the Lua chunk can enter editor callbacks. Keep
    -- one execution per root and expose the previous snapshot during that read.
    if not entry.loading and (force or entry.stamp ~= stamp) then
        entry.stamp = stamp
        entry.loading = true
        read(root, entry, stat, reason, code)
        entry.loading = nil
    end

    local result = context(root, entry)

    return result, result.error
end

---Load .orgsidian.lua and resolve fresh options without configuring plugins.
---@param root string
---@return orgsidian.WorkspaceContext
---@return string? error
function M.load(root)
    return load_root(root, false)
end

---Recheck trust and execute again even if the filesystem stamp is unchanged.
---@param root string
---@return orgsidian.WorkspaceContext
---@return string? error
function M.reload(root)
    return load_root(root, true)
end

---Resolve using the existing discovery rule; outside/tool buffers return nil.
---@param buf? integer
---@return orgsidian.WorkspaceContext?
---@return string? error
function M.for_buffer(buf)
    local root = require("orgsidian.vault").find_root(buf)

    if root then
        return M.load(root)
    end
end

---Forget cached code results, including the last good fallback.
---@param root? string Omit to clear every vault.
function M.clear(root)
    if root then
        cache[require("orgsidian.paths").canonical(directory(root))] = nil
    else
        cache = {}
    end
end

return M
