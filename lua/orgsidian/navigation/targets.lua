local M = {}

---@param path string
---@param row? integer Zero-based row.
---@return lsp.Location
function M.location(path, row)
    local position = { line = row or 0, character = 0 }

    return {
        uri = vim.uri_from_fname(path),
        range = {
            start = position,
            ["end"] = vim.deepcopy(position),
        },
    }
end

local function normalize(text)
    return vim.fn.tolower(require("obsidian.parse.header").normalize_anchor(text))
end

---@param file OrgFile
---@param selector? string
---@return lsp.Location[]
function M.org(file, selector)
    if not selector or selector == "" then
        return { M.location(file.filename) }
    end

    if selector:match("^%d+$") then
        local row = tonumber(selector) - 1

        return row >= 0 and row < #file.lines and { M.location(file.filename, row) } or {}
    end

    local matches = {}
    local title = selector:gsub("^[#*]", "")

    -- A #fragment first addresses CUSTOM_ID, then a heading (Obsidian spelling).
    if selector:sub(1, 1) == "#" then
        for _, headline in ipairs(file:find_headlines_with_property("custom_id", title)) do
            matches[#matches + 1] = M.location(file.filename, headline:get_range().start_line - 1)
        end

        if #matches > 0 then
            return matches
        end
    end

    for _, headline in ipairs(file:get_headlines()) do
        if normalize(headline:get_title()) == normalize(title) then
            matches[#matches + 1] = M.location(file.filename, headline:get_range().start_line - 1)
        end
    end

    return matches
end

---@param files OrgFiles
---@param id string
---@return lsp.Location[]
function M.id(files, id)
    local matches = {}

    for _, file in ipairs(files:find_files_with_property("id", id)) do
        matches[#matches + 1] = M.location(file.filename)
    end

    for _, headline in ipairs(files:find_headlines_with_property("id", id)) do
        matches[#matches + 1] = M.location(headline.file.filename, headline:get_range().start_line - 1)
    end

    return matches
end

---@param path string
---@param selector? string
---@return lsp.Location[]
function M.markdown(path, selector)
    if not selector or selector == "" then
        return { M.location(path) }
    end

    local buf = require("orgsidian.paths").loaded_buffer(path)
    local lines = buf and vim.api.nvim_buf_get_lines(buf, 0, -1, false) or vim.fn.readfile(path)

    if selector:match("^%d+$") then
        local row = tonumber(selector) - 1

        return row >= 0 and row < #lines and { M.location(path, row) } or {}
    end

    -- Reuse the native section scanner: fences, comments, Setext headings,
    -- nested headings and structured Markdown blocks keep Obsidian semantics.
    local sections, blocks = require("obsidian.section").parse(lines, { collect_blocks = true })
    local block = selector:match("^#?(%^.+)$")

    if block then
        local match = blocks[block]

        return match and { M.location(path, match.section.range.start_row) } or {}
    end

    local wanted = normalize(selector:gsub("^%*", ""))
    local matches = {}

    for _, section in ipairs(sections) do
        if section.header then
            local nested = section.anchor
            local parent = section.parent

            while parent and parent.header do
                nested = parent.anchor .. nested
                parent = parent.parent
            end

            if wanted == normalize(section.anchor) or vim.endswith(normalize(nested), wanted) then
                matches[#matches + 1] = M.location(path, section.range.start_row)
            end
        end
    end

    return matches
end

return M
