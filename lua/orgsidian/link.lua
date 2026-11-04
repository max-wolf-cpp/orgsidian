local M = {}

---@class OrgsidianLink
---@field path string
---@field selector? string
---@field id? string
---@field wiki boolean

---Split before decoding: an encoded # belongs to the filename, not the anchor.
---@param target string
---@param wiki? boolean
---@return OrgsidianLink?
function M.parse(target, wiki)
    target = vim.trim(target)
    local id = target:match("^id:([^:]+)")

    if id then
        return {
            path = "",
            id = vim.uri_decode(id),
            wiki = false,
        }
    end

    local scheme = target:match("^([%w+.-]+):")

    if scheme and scheme ~= "file" and not target:match("^%a:[/\\]") then
        return nil
    end

    target = target:gsub("^file:", "")
    local separator = target:find("::", 1, true)
    local width = 2

    if not separator then
        separator = target:find("#", 1, true)
        width = 0 -- Keep # to distinguish anchors from Org text searches.
    end

    local path = separator and target:sub(1, separator - 1) or target
    local selector = separator and target:sub(separator + width) or nil
    local decoded_path = scheme == "file" and path:sub(1, 2) == "//" and vim.uri_to_fname("file:" .. path)
        or vim.uri_decode(path)

    return {
        path = decoded_path:gsub("\\", "/"),
        selector = selector and vim.uri_decode(selector) or nil,
        wiki = wiki or false,
    }
end

---Use Obsidian's parser for labels, embeds and escaped link syntax.
---@param raw string
---@return OrgsidianLink?
function M.markdown(raw)
    local ref = require("obsidian.parse.refs").parse(raw)

    if not ref or ref.kind == "footnote" then
        return nil
    end

    local target = require("obsidian.link.parser").format(ref.target, ref.anchor, ref.block)

    return M.parse(target, ref.kind == "wiki")
end

return M
