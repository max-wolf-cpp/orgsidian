local M = {}
local namespace = vim.api.nvim_create_namespace("orgsidian.annotations")
local paths = require("orgsidian.paths")
local defaults = require("orgsidian.ui.options").annotations
local config = vim.deepcopy(defaults)
local inserting = {}

local function shorten(text)
    text = text:gsub("%s+", " ")

    if vim.fn.strdisplaywidth(text) <= config.max_title_width then
        return text
    end

    for count = 1, vim.fn.strchars(text) do
        local prefix = vim.fn.strcharpart(text, 0, count)

        if vim.fn.strdisplaywidth(prefix) > config.max_title_width - 1 then
            return vim.fn.strcharpart(text, 0, count - 1) .. "…"
        end
    end

    return text
end

local function chunks(group, root)
    local result = { { group.scope.kind == "file" and "↳ File: " or "↳ ", "Comment" } }
    local entries = {}

    for _, category in ipairs({ group.tasks, group.documents, group.objects }) do
        vim.list_extend(entries, category)
    end

    for i = 1, math.min(#entries, config.max_items) do
        local object = entries[i].object

        if i > 1 then
            result[#result + 1] = { " · ", "Comment" }
        end

        if object.state then
            local group_name = object.state == "TODO" and "@org.keyword.todo"
                or object.state == "DONE" and "@org.keyword.done"
                or "@org.keyword.face." .. object.state
            result[#result + 1] = { object.state .. " ", group_name }
            result[#result + 1] = { shorten(object.title), "Comment" }
        else
            local label = vim.fs.relpath(root, object.path) or object.path

            if object.kind ~= "file" then
                label = label .. " # " .. object.title
            end
            result[#result + 1] = { shorten(label), "Comment" }
        end
    end

    if #entries > config.max_items then
        result[#result + 1] = { " · +" .. (#entries - config.max_items), "Comment" }
    end

    return result
end

local function anchor(doc, scope, lines)
    local position = config.mode == "block" and "below" or config.position
    local heading = scope.kind == "heading" and scope or nil

    if scope.kind == "file" then
        for _, candidate in ipairs(doc.headings) do
            if candidate.level == 1 then
                heading = candidate
                break
            end
        end
    end

    if heading then
        -- Cached snapshots may precede an edit or a disk change. Never attach
        -- an old heading position to unrelated text while the next scan runs.
        if lines[heading.row + 1] ~= heading.source then
            return
        end

        if position == "below" and heading.heading_end_row > heading.row + 1 then
            -- Setext underlines can be concealed as entire lines by Markdown
            -- rendering. Anchor above the following row (including EOF) so
            -- the contextual line remains below the complete heading.
            return heading.heading_end_row, true, false
        end

        local row = position == "after" and heading.row or heading.heading_end_row - 1

        if row >= #lines then
            return
        end

        return row, false, position == "after"
    end

    local row = doc.body_row or 0

    if row < #lines then
        return row, true, false
    end

    return #lines - 1, false, false
end

local function block_width(buf)
    local width = config.block_width
    -- Extmarks belong to the buffer. Use the narrowest visible text area so a
    -- document shown in multiple splits remains readable in every window.
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        local info = vim.fn.getwininfo(win)[1]
        width = math.min(width, vim.api.nvim_win_get_width(win) - info.textoff)
    end

    return math.max(8, width)
end

function M.clear(buf)
    vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    vim.b[buf].orgsidian_annotations_ready = nil
    inserting[buf] = nil
end

function M.render(buf, graph)
    vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    vim.b[buf].orgsidian_annotations_ready = graph ~= nil

    if config.mode == "off" or inserting[buf] or not graph then
        return
    end

    local path = vim.api.nvim_buf_get_name(buf)
    local doc = graph.documents[paths.canonical(path)]

    if not doc then
        return
    end

    local lines, slots, ordered = vim.api.nvim_buf_get_lines(buf, 0, -1, false), {}, {}
    local width = config.mode == "block" and block_width(buf)

    for _, group in ipairs(require("orgsidian.context").scopes(graph, path)) do
        local row, above, after = anchor(doc, group.scope, lines)

        if row then
            local key = row .. ":" .. tostring(above) .. ":" .. tostring(after)
            local slot = slots[key]

            if not slot then
                slot = { row = row, above = above, after = after, lines = {} }
                slots[key] = slot
                ordered[#ordered + 1] = slot
            end

            if config.mode == "block" then
                vim.list_extend(
                    slot.lines,
                    require("orgsidian.ui.annotation_block").lines(group, graph.root, width, config.gap)
                )
            else
                local content = chunks(group, graph.root)
                table.insert(content, 1, { string.rep(" ", config.gap), "Comment" })
                slot.lines[#slot.lines + 1] = content
            end
        end
    end

    for _, slot in ipairs(ordered) do
        local opts = { priority = 5000 }

        if slot.after then
            local text = {}

            for i, line in ipairs(slot.lines) do
                if i > 1 then
                    text[#text + 1] = { "  |  ", "Comment" }
                end

                vim.list_extend(text, line)
            end
            opts.virt_text, opts.virt_text_pos, opts.hl_mode = text, "eol", "combine"
        else
            opts.virt_lines, opts.virt_lines_above = slot.lines, slot.above
        end

        vim.api.nvim_buf_set_extmark(buf, namespace, slot.row, 0, opts)
    end
end

function M.configure(action)
    if vim.tbl_contains({ "after", "below" }, action) then
        config.position, config.mode = action, "line"
    elseif vim.tbl_contains({ "line", "block", "off" }, action) then
        config.mode = action
    else
        return false
    end

    require("orgsidian.ui.buffers").redraw()

    return true
end

function M.setup(opts)
    require("orgsidian.ui.options").validate({ annotations = opts })
    config = vim.tbl_extend("force", {}, defaults, opts or {})

    inserting = {}
    local group = vim.api.nvim_create_augroup("OrgsidianAnnotations", { clear = true })
    vim.api.nvim_create_autocmd({ "WinResized", "BufWinEnter", "WinClosed" }, {
        group = group,
        callback = function()
            if config.mode == "block" then
                vim.schedule(function()
                    require("orgsidian.ui.buffers").redraw()
                end)
            end
        end,
    })
    vim.api.nvim_create_autocmd({ "InsertEnter", "InsertLeave" }, {
        group = group,
        callback = function(ev)
            inserting[ev.buf] = ev.event == "InsertEnter" or nil
            require("orgsidian.ui.buffers").redraw(ev.buf)
        end,
    })
end

return M
