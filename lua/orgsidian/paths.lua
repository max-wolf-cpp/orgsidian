local M = {}
local vaults = require("orgsidian.vault")

local function fold_case(path)
    return vim.fn.has("win32") == 1 and path:lower() or path
end

function M.canonical(path)
    local normalized = vim.fs.normalize(vim.uv.fs_realpath(path) or path)

    return fold_case(normalized)
end

function M.loaded_buffer(path)
    local key = M.canonical(path)

    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) and M.canonical(vim.api.nvim_buf_get_name(buf)) == key then
            return buf
        end
    end
end

function M.in_vault(path, root)
    local real = vim.uv.fs_realpath(path) or path
    local owner = vaults.find_root_for_path(real)

    return owner ~= nil and M.canonical(owner) == M.canonical(root)
end

local function exists(path)
    local stat = vim.uv.fs_stat(path)

    if stat and stat.type == "file" then
        return true
    end

    return M.loaded_buffer(path) ~= nil
end

---Explicit paths take precedence. Short wiki names can have multiple matches.
---@param link OrgsidianLink
---@param source string
---@param root string
---@param filenames string[]|fun(): string[] Supplies fallback candidates on demand.
---@return string[]
function M.resolve(link, source, root, filenames)
    local path = link.path
    local absolute = path:match("^/") or path:match("^%a:/") or path:match("^~/")
    local candidates

    if absolute then
        candidates = { path:match("^~/") and vim.fs.joinpath(vim.uv.os_homedir(), path:sub(3)) or path }
    elseif link.wiki then
        candidates = { vim.fs.joinpath(root, path), vim.fs.joinpath(vim.fs.dirname(source), path) }
    else
        candidates = { vim.fs.joinpath(vim.fs.dirname(source), path), vim.fs.joinpath(root, path) }
    end

    for _, candidate in ipairs(candidates) do
        candidate = vim.fs.normalize(candidate)

        if exists(candidate) and M.in_vault(candidate, root) then
            local buf = M.loaded_buffer(candidate)

            return { buf and vim.api.nvim_buf_get_name(buf) or candidate }
        end
    end

    if not link.wiki or absolute or path:match("^%.") then
        return {}
    end

    local all_files = type(filenames) == "function" and filenames() or filenames
    local suffix = "/" .. fold_case(vim.fs.normalize(path))
    local matches, seen = {}, {}

    for _, filename in ipairs(all_files) do
        local key = M.canonical(filename)

        if vim.endswith(key, suffix) and not seen[key] and exists(filename) and M.in_vault(filename, root) then
            seen[key] = true
            matches[#matches + 1] = filename
        end
    end

    table.sort(matches)

    return matches
end

return M
