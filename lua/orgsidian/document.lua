local M = {}
local paths = require("orgsidian.paths")

---@class OrgsidianObject
---@field key string
---@field path string
---@field kind string
---@field title string
---@field row integer Zero-based position.
---@field end_row integer Exclusive end.
---@field level? integer
---@field heading_end_row? integer Exclusive end of heading text/underline.
---@field source? string First source line of a heading.
---@field parent? string
---@field state? string
---@field done? boolean
---@field priority? string
---@field project? string
---@field scheduled? string
---@field deadline? string
---@field id? string
---@field custom_id? string
---@field anchor? string
---@field nested_anchor? string

function M.anchor(text)
    return vim.fn.tolower(require("obsidian.parse.header").normalize_anchor(text))
end

function M.object(doc, kind, title, row, end_row)
    local object = {
        key = paths.canonical(doc.path) .. "#" .. kind .. ":" .. row,
        path = doc.path,
        kind = kind,
        title = title,
        row = row,
        end_row = end_row,
    }
    doc.objects[#doc.objects + 1] = object

    return object
end

---Find the containing section, never an ancestor task's inherited relations.
function M.owner(doc, row)
    local owner = doc.file

    for _, heading in ipairs(doc.headings) do
        if row >= heading.row and row < heading.end_row then
            owner = heading
        end
    end

    return owner
end

local function reference(doc, raw, row, col, format)
    doc.references[#doc.references + 1] = {
        raw = raw,
        row = row,
        col = col,
        format = format,
        owner = M.owner(doc, row).key,
    }
end

local function markdown(doc, lines)
    local Document = require("obsidian.parse.document")
    local Range = require("obsidian.range")
    local syntax = Document.parse(lines)
    doc.body_row = syntax.frontmatter and syntax.frontmatter.range.end_row or 0
    local sections, blocks = require("obsidian.section").parse(lines, { document = syntax, collect_blocks = true })
    local sections_to_objects = {}

    for _, section in ipairs(sections) do
        if section.header then
            local object = M.object(doc, "heading", section.header, section.range.start_row, section.range.end_row)
            object.level, object.heading_end_row = section.level, section.heading_range.end_row
            object.source = lines[object.row + 1]
            object.anchor = M.anchor(section.anchor)
            local parent = sections_to_objects[section.parent]
            object.parent = parent and parent.key or doc.file.key
            object.nested_anchor = parent and (parent.nested_anchor .. object.anchor) or object.anchor
            sections_to_objects[section] = object
            doc.headings[#doc.headings + 1] = object
        end
    end

    -- A block's location is its block start; its display scope is its heading.
    local block_ids = {}

    for row, line in ipairs(lines) do
        for _, match in ipairs(require("obsidian.parse.block_id").extract(line, { row = row - 1, lexical = true })) do
            if not syntax:intersects(match.range, Document.BODY_EXCLUSIONS) then
                block_ids[match.raw] = block_ids[match.raw] or {}
                table.insert(block_ids[match.raw], row)
            end
        end
    end

    for id, rows in pairs(block_ids) do
        local block = blocks[id]

        for _, row in ipairs(rows) do
            local start_row = #rows == 1 and block and block.section.range.start_row or row - 1
            local end_row = #rows == 1 and block and block.section.range.end_row or row
            local object = M.object(doc, "block", id, start_row, end_row)
            object.anchor = "#" .. id
            object.parent = M.owner(doc, row - 1).key
        end
    end

    if syntax.frontmatter and syntax.frontmatter.body_range then
        local range = syntax.frontmatter.body_range
        local ok, metadata = pcall(
            require("obsidian.yaml").loads,
            table.concat(vim.list_slice(lines, range.start_row + 1, range.end_row), "\n")
        )

        if ok and type(metadata) == "table" then
            local aliases = metadata.aliases or {}
            doc.aliases = type(aliases) == "string" and { aliases } or type(aliases) == "table" and aliases or {}

            if metadata.id ~= nil then
                doc.aliases[#doc.aliases + 1] = tostring(metadata.id)
            end
        end
    end

    for row, line in ipairs(lines) do
        for _, ref in ipairs(require("obsidian.parse.refs").extract(line, { row = row - 1, lexical = true })) do
            local origin = Range.new(row - 1, ref.range.start_col, row - 1, ref.range.start_col + 1)

            if
                ref.kind ~= "footnote"
                and not syntax:intersects(origin, Document.INLINE_EXCLUSIONS)
                and not syntax:intersects(ref.range, Document.COMMENTS)
            then
                reference(doc, ref.raw, row - 1, ref.range.start_col, "markdown")
            end
        end
    end
end

local function org(doc, lines)
    local file = require("orgmode.files.file"):new({ filename = doc.path, lines = lines })
    -- Parse this snapshot, not a different version in the native buffer cache.
    file.bufnr = function()
        return -1
    end
    doc.file.id = file:get_property("id")
    local parents = {}

    for _, headline in ipairs(file:get_headlines_including_archived()) do
        local range = headline:get_range()
        local object = M.object(doc, "heading", headline:get_title(), range.start_line - 1, range.end_line)
        object.level, object.heading_end_row = headline:get_level(), range.start_line
        object.source = lines[object.row + 1]
        local state, _, state_type = headline:get_todo()
        object.state, object.done = state, state_type == "DONE"
        local priority = headline:get_priority()
        object.priority = priority ~= "" and priority or nil
        local own = headline:get_own_properties()
        object.id, object.custom_id = own.id, own.custom_id
        object.anchor = M.anchor(object.title)
        local parent = headline:get_parent_headline()
        local parent_object = parent and parent.headline and parents[parent:get_range().start_line]
        object.parent = parent_object and parent_object.key or doc.file.key
        object.project = parent_object and (parent_object.project or parent_object.title) or nil
        object.nested_anchor = parent_object and (parent_object.nested_anchor .. object.anchor) or object.anchor
        local dates = headline:get_plan_dates()

        for _, name in ipairs({ "SCHEDULED", "DEADLINE" }) do
            local date = vim.tbl_get(dates, name, 1)

            if date then
                object[name:lower()] = date:to_string()
            end
        end
        parents[range.start_line] = object
        doc.headings[#doc.headings + 1] = object
    end

    for _, link in ipairs(file:get_links()) do
        reference(doc, link.url:to_string(), link.range.start_line - 1, link.range.start_col - 1, "org")
    end
end

local function org_snapshot(doc, lines, options)
    local config = require("orgmode.config")
    local previous_opts, previous_keywords, previous_priorities = config.opts, config.todo_keywords, config.priorities

    -- Native headlines read this singleton even for a detached OrgFile.
    -- Scope it to this synchronous parse and restore it before yielding.
    config.opts = options
    config.todo_keywords, config.priorities = nil, nil
    local ok, err = pcall(org, doc, lines)
    config.opts = previous_opts
    config.todo_keywords, config.priorities = previous_keywords, previous_priorities

    if not ok then
        error(err, 0)
    end
end

---Store only values and positions. Tree-sitter nodes must not outlive an edit.
function M.parse(path, lines, org_options)
    local doc = { path = path, objects = {}, headings = {}, references = {}, aliases = {}, body_row = 0 }
    doc.format = path:lower():match("%.org$") and "org" or "markdown"
    doc.file = M.object(doc, "file", vim.fs.basename(path), 0, math.max(1, #lines))

    if doc.format == "markdown" then
        markdown(doc, lines)
    elseif org_options then
        org_snapshot(doc, lines, org_options)
    else
        org(doc, lines)
    end

    return doc
end

return M
