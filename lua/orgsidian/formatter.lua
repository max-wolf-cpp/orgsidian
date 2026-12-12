local M = {}
local expression = 'v:lua.require("orgsidian.formatter").expression()'
local attached = {}

---@class orgsidian.FormatterOptions
---@field format_on_save? boolean

function M.validate(options)
    vim.validate("opts.formatter", options, "table", true)
    options = options or {}

    vim.validate("opts.formatter.format_on_save", options.format_on_save, "boolean", true)
end

local function supported(buf)
    return vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" and vim.bo[buf].filetype == "org"
end

local function writable(buf)
    return supported(buf) and vim.bo[buf].modifiable and not vim.bo[buf].readonly
end

local function in_buffer(buf, action)
    buf = buf or vim.api.nvim_get_current_buf()

    if not writable(buf) then
        return false
    end

    if buf == vim.api.nvim_get_current_buf() then
        return action()
    end

    return vim.api.nvim_buf_call(buf, action)
end

function M.tag_column(buf)
    local workspace = require("orgsidian.workspace").for_buffer(buf)
    local options = require("orgsidian.workspace.org").options(workspace)

    return options and options.org_tags_column or require("orgmode.config").org_tags_column
end

function M.align_tags(prefix, text, column)
    prefix = prefix:gsub("%s+$", "")
    column = column or M.tag_column()
    local target = column < 0 and math.abs(column) - vim.fn.strdisplaywidth(text) or column
    local gap = math.max(1, target - vim.fn.strdisplaywidth(prefix))

    return prefix .. string.rep(" ", gap) .. text
end

---Format Org structure only. Never fall back to Vim's paragraph reflow: a
---planning timestamp or a headline tag list must remain on its original line.
local function format_range(first, last)
    local buf = vim.api.nvim_get_current_buf()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local column = M.tag_column(buf)
    first, last = math.max(1, first), math.min(#lines, last)
    local file = require("orgmode.files.file"):new({ filename = vim.api.nvim_buf_get_name(buf), lines = lines })
    file.bufnr = function()
        return -1
    end

    local edits = {}
    local function replace(start_row, end_row, content)
        if not vim.deep_equal(vim.list_slice(lines, start_row + 1, end_row), content) then
            edits[#edits + 1] = { first = start_row, last = end_row, lines = content }
        end
    end

    for _, headline in ipairs(file:get_headlines_including_archived()) do
        local _, tags = headline:get_own_tags()

        if tags then
            local row, col = tags:start()

            if row + 1 >= first and row + 1 <= last then
                local prefix = lines[row + 1]:sub(1, col)
                local text = file:get_node_text(tags)
                -- Preserve tag identities verbatim, including hyphens.
                replace(row, row + 1, { M.align_tags(prefix, text, column) })
            end
        end

        local logbook = headline:get_logbook()

        for _, item in ipairs(logbook and logbook.items or {}) do
            local row = item.start_time.range.start_line

            if item.duration and row >= first and row <= last then
                local text = lines[row]:gsub("%s*=>%s*[%-%+]?%d+:%d+%s*$", "")
                replace(row - 1, row, { text .. " => " .. item.duration:to_string("HH:MM") })
            end
        end
    end

    for _, node in ipairs(file:get_ts_captures("(table) @table")) do
        local row, col = node:start()
        local tbl = require("orgmode.files.elements.table").from_current_node({ row + 1, col + 1 })

        if tbl and tbl.range.start_line >= first and tbl.range.end_line <= last then
            local indent = require("orgmode.config"):get_indent(col, buf)
            replace(
                tbl.range.start_line - 1,
                tbl.range.end_line,
                vim.tbl_map(function(line)
                    return indent .. line
                end, tbl:draw())
            )
        end
    end

    table.sort(edits, function(a, b)
        return a.first > b.first
    end)
    local view = vim.fn.winsaveview()

    for i, edit in ipairs(edits) do
        if i > 1 then
            vim.cmd("undojoin")
        end

        vim.api.nvim_buf_set_lines(buf, edit.first, edit.last, false, edit.lines)
    end

    vim.fn.winrestview(view)
end

---@param first integer One-based inclusive start line.
---@param last integer One-based inclusive end line.
---@param buf? integer
function M.range(first, last, buf)
    return in_buffer(buf, function()
        format_range(first, last)

        return true
    end)
end

---@param buf? integer Defaults to the current buffer.
function M.document(buf)
    return in_buffer(buf, function()
        format_range(1, vim.api.nvim_buf_line_count(0))

        return true
    end)
end

function M.expression()
    if not vim.tbl_contains({ "i", "R", "ic", "ix" }, vim.fn.mode()) then
        M.range(vim.v.lnum, vim.v.lnum + vim.v.count - 1)
    end
    -- Nonzero enables Vim's internal wrapping, including automatic textwidth
    -- formatting in insert mode. Org syntax must never take that fallback.
    return 0
end

local function detach(buf)
    local previous = attached[buf]
    attached[buf] = nil

    if not previous or not vim.api.nvim_buf_is_valid(buf) then
        return
    end

    if vim.bo[buf].formatexpr == expression then
        vim.bo[buf].formatexpr = previous.formatexpr
    end

    for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
        if mapping.callback == M.document then
            vim.keymap.del("n", mapping.lhs, { buffer = buf })
        end
    end
end

local function attach(buf)
    if not supported(buf) then
        detach(buf)

        return
    end

    attached[buf] = attached[buf] or { formatexpr = vim.bo[buf].formatexpr }
    vim.bo[buf].formatexpr = expression

    vim.keymap.set("n", "<leader>of", M.document, {
        buffer = buf,
        desc = "Org: Format document",
    })
end

function M.setup()
    local group = vim.api.nvim_create_augroup("OrgsidianFormatter", { clear = true })

    vim.api.nvim_create_autocmd({ "FileType", "BufEnter" }, {
        group = group,
        callback = function(event)
            attach(event.buf)
        end,
        desc = "Attach structural Org formatting",
    })

    vim.api.nvim_create_autocmd("BufWritePre", {
        group = group,
        callback = function(event)
            if not writable(event.buf) then
                return
            end

            local options = require("orgsidian.config").for_buffer(event.buf).formatter or {}

            if options.format_on_save then
                M.document(event.buf)
            end
        end,
        desc = "Format Org before writing when explicitly enabled",
    })

    vim.api.nvim_create_autocmd("BufWipeout", {
        group = group,
        callback = function(event)
            attached[event.buf] = nil
        end,
    })

    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) then
            attach(buf)
        end
    end
end

return M
