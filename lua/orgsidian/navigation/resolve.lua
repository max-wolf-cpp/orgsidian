local M = {}
local paths = require("orgsidian.paths")
local targets = require("orgsidian.navigation.targets")
local vaults = require("orgsidian.vault")

---Resolve only crossings. Returning nil delegates to the original plugin.
---An empty result consumes a broken crossing, preventing accidental note creation
---or opening an Org task in an external application.
---@param link? OrgsidianLink
---@param from "markdown"|"org"
---@param buf? integer
---@return lsp.Location[]?
---@return string?
function M.resolve(link, from, buf)
    buf = buf or vim.api.nvim_get_current_buf()
    local root = vaults.find_root(buf)

    if not link or not root then
        return nil
    end

    local extension = link.path:lower():match("%.([^. /]+)$")
    local to_org = from == "markdown" and (link.id ~= nil or extension == "org")
    local to_markdown = from == "org" and (extension == "md" or extension == "qmd")

    if not to_org and not to_markdown then
        return nil
    end

    local options = require("orgsidian.config").options.navigation or {}

    if to_markdown then
        if options.prepare_markdown then
            options.prepare_markdown(buf)
        else
            local workspace = require("orgsidian.workspace").load(root)
            require("orgsidian.workspace.obsidian").ensure(buf, workspace)
        end
    end

    local files = to_org and require("orgsidian.navigation.files").get(buf, root) or nil
    local result = {}

    if link.id then
        files:load_sync(true)
        result = targets.id(files, link.id)
    else
        local candidates = paths.resolve(link, vim.api.nvim_buf_get_name(buf), root, function()
            if not files then
                return {}
            end

            files:load_sync(true)

            return files:filenames()
        end)

        for _, path in ipairs(candidates) do
            local matches

            if to_org then
                local file = files:load_file_sync(path)
                matches = file and targets.org(file, link.selector) or {}
            else
                matches = targets.markdown(path, link.selector)
            end

            vim.list_extend(result, matches)
        end
    end

    if #result == 0 then
        local target = link.id and ("id:" .. link.id) or link.path

        if link.selector and link.selector ~= "" then
            target = target .. " (" .. link.selector .. ")"
        end

        return result, "Link target not found in this vault: " .. target
    end

    return result
end

return M
