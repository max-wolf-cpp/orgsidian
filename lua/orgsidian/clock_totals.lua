local M = {}
local namespace = vim.api.nvim_create_namespace("orgmode.clock_totals")
local buffers = {}
local minute_timer
local update_timer

local function cookies(headline, line)
    local item = headline:node():field("item")[1]

    if not item then
        return {}
    end

    local _, start_col, _, end_col = item:range()
    local excluded = {}

    for child in item:iter_children() do
        if child:named() and child:type() ~= "expr" then
            local _, first, _, last = child:range()
            excluded[#excluded + 1] = { first + 1, last }
        end
    end

    for _, delimiter in ipairs({ "=", "~" }) do
        for first, text in line:gmatch("()(" .. delimiter .. ".-" .. delimiter .. ")") do
            excluded[#excluded + 1] = { first, first + #text - 1 }
        end
    end

    local result, offset = {}, start_col + 1

    while offset <= end_col do
        local first, last, value = line:find("%[([^%[%]]*)%]", offset)

        if not first or last > end_col then
            break
        end

        local valid = value == "hh:mm" or value:match("^%d+:[0-5]%d$")
        local before, after = line:sub(first - 1, first - 1), line:sub(last + 1, last + 1)
        valid = valid and (first == start_col + 1 or before:match("%s")) and (last == end_col or after:match("%s"))

        for _, range in ipairs(excluded) do
            if first <= range[2] and last >= range[1] then
                valid = false
            end
        end

        if valid then
            result[#result + 1] = { first = first, last = last }
        end
        offset = last + 1
    end

    return result
end

local function supported(buf)
    return vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" and vim.bo[buf].filetype == "org"
end

local function snapshot(buf)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local text = table.concat(lines, "\n")

    if not text:find("[hh:mm]", 1, true) and not text:find("%[%d+:[0-5]%d%]") then
        return {}
    end

    local file = require("orgmode.files.file"):new({
        filename = vim.api.nvim_buf_get_name(buf),
        lines = lines,
    })
    -- Read this exact unsaved snapshot, independently of the native file cache.
    file.bufnr = function()
        return -1
    end

    local sections, ancestors = {}, {}

    for _, headline in ipairs(file:get_headlines_including_archived()) do
        local level = headline:get_level()

        while #ancestors > 0 and ancestors[#ancestors].level >= level do
            table.remove(ancestors)
        end

        local current = {
            row = headline:get_range().start_line - 1,
            level = level,
            parent = ancestors[#ancestors],
            minutes = 0,
            active = {},
        }
        current.text = lines[current.row + 1]
        current.cookies = cookies(headline, current.text)
        local _, tags = headline:get_own_tags()
        current.tags = tags and file:get_node_text(tags) or nil
        sections[#sections + 1] = current
        ancestors[#ancestors + 1] = current
        local logbook = headline:get_logbook()

        if logbook then
            for _, item in ipairs(logbook.items) do
                if item.duration then
                    current.minutes = current.minutes + math.max(0, item.duration.minutes)
                elseif item.start_time and not item.end_time then
                    current.active[#current.active + 1] = item.start_time.timestamp
                end
            end
        end
    end
    -- Each headline starts with its own intervals. Fold child totals into
    -- their direct parent once, from leaves upwards, including skipped levels.
    for i = #sections, 1, -1 do
        local section = sections[i]

        if section.parent then
            section.parent.minutes = section.parent.minutes + section.minutes
            vim.list_extend(section.parent.active, section.active)
            section.parent = nil
        end
    end

    return vim.tbl_filter(function(section)
        return #section.cookies > 0
    end, sections)
end

local function clear(buf)
    if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    end
end

local function forget(buf)
    local state = buffers[buf]

    if state then
        buffers[buf] = nil
        state.debounce:stop()
        state.debounce:close()
    end

    clear(buf)

    if vim.api.nvim_buf_is_valid(buf) then
        for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
            if mapping.callback == M.update then
                vim.keymap.del("n", mapping.lhs, { buffer = buf })
            end
        end
    end
end

function M.refresh(buf, force)
    buf = buf or vim.api.nvim_get_current_buf()
    local state = buffers[buf]

    if not state then
        return
    end

    if not supported(buf) then
        forget(buf)
        update_timer()

        return
    end
    -- Do not rewrite a marker while the user is still typing it.
    if vim.api.nvim_get_current_buf() == buf and vim.fn.mode():match("^[iR]") then
        return
    end

    local history = vim.api.nvim_buf_call(buf, vim.fn.undotree)

    if force then
        state.history = nil
    elseif state.undo_seq and state.undo_seq ~= history.seq_cur then
        state.history = history.seq_cur <= state.undo_last or nil
    end

    local tick = vim.api.nvim_buf_get_changedtick(buf)

    if state.tick ~= tick then
        local ok, sections = pcall(snapshot, buf)
        -- Incomplete source while editing must not leave old totals at new rows.
        state.sections, state.tick = ok and sections or {}, tick
    end

    clear(buf)
    local now = os.time()
    local edits = {}
    local column

    for _, section in ipairs(state.sections) do
        local minutes = section.minutes

        for _, start in ipairs(section.active) do
            minutes = minutes + math.floor(math.max(0, now - start) / 60)
        end

        if not state.history and vim.bo[buf].modifiable and not vim.bo[buf].readonly then
            local value = ("[%d:%02d]"):format(math.floor(minutes / 60), minutes % 60)
            local parts, updated, offset, delta = {}, {}, 1, 0

            for _, cookie in ipairs(section.cookies) do
                parts[#parts + 1] = section.text:sub(offset, cookie.first - 1)
                parts[#parts + 1] = value
                updated[#updated + 1] = { first = cookie.first + delta, last = cookie.first + delta + #value - 1 }
                delta = delta + #value - (cookie.last - cookie.first + 1)
                offset = cookie.last + 1
            end
            parts[#parts + 1] = section.text:sub(offset)
            local text = table.concat(parts)

            if section.tags then
                local formatter = require("orgsidian.formatter")
                column = column or formatter.tag_column(buf)
                text = formatter.align_tags(text:sub(1, #text - #section.tags), section.tags, column)
            end

            if text ~= section.text then
                edits[#edits + 1] = { section = section, text = text, cookies = updated }
            end
        end
    end

    if #edits > 0 then
        state.writing = true
        local ok, err = pcall(vim.api.nvim_buf_call, buf, function()
            for i = #edits, 1, -1 do
                local edit = edits[i]

                if i < #edits then
                    vim.cmd("undojoin")
                end

                vim.api.nvim_buf_set_lines(buf, edit.section.row, edit.section.row + 1, false, { edit.text })
                edit.section.text, edit.section.cookies = edit.text, edit.cookies
            end
        end)
        state.writing = nil

        if not ok then
            error(err)
        end
        -- These edits only change cookies/padding. All parsed clock intervals
        -- and heading rows remain valid; avoid parsing our own writes again.
        state.tick = vim.api.nvim_buf_get_changedtick(buf)
    end
    history = vim.api.nvim_buf_call(buf, vim.fn.undotree)
    state.undo_seq, state.undo_last = history.seq_cur, history.seq_last

    for _, section in ipairs(state.sections) do
        local highlight = #section.active > 0 and "OrgClockTotalActive" or "OrgClockTotal"

        for _, cookie in ipairs(section.cookies) do
            vim.api.nvim_buf_set_extmark(buf, namespace, section.row, cookie.first - 1, {
                end_col = cookie.last,
                hl_group = highlight,
                virt_text = { { "⏱ ", highlight } },
                virt_text_pos = "inline",
                priority = 210,
            })
        end
    end

    update_timer()
end

update_timer = function()
    local active = false

    for buf, state in pairs(buffers) do
        if
            supported(buf)
            and not state.history
            and vim.bo[buf].modifiable
            and not vim.bo[buf].readonly
            and #vim.fn.win_findbuf(buf) > 0
        then
            for _, section in ipairs(state.sections or {}) do
                active = active or #section.active > 0
            end
        end
    end

    if active and not minute_timer then
        minute_timer = assert(vim.uv.new_timer())
        minute_timer:start(
            60000,
            60000,
            vim.schedule_wrap(function()
                for buf in pairs(buffers) do
                    if supported(buf) and #vim.fn.win_findbuf(buf) > 0 then
                        M.refresh(buf)
                    end
                end
            end)
        )
    elseif not active and minute_timer then
        minute_timer:stop()
        minute_timer:close()
        minute_timer = nil
    end
end

local function queue(buf)
    local state = buffers[buf]

    if not state then
        return
    end

    state.debounce:start(
        150,
        0,
        vim.schedule_wrap(function()
            if buffers[buf] == state then
                M.refresh(buf)
            end
        end)
    )
end

local function attach(buf)
    if not supported(buf) then
        forget(buf)
        update_timer()

        return
    end

    vim.keymap.set("n", "<leader>oxt", M.update, {
        buffer = buf,
        desc = "Org: Update time cookies",
    })

    if not buffers[buf] then
        local state = { debounce = assert(vim.uv.new_timer()), sections = {} }
        buffers[buf] = state
        vim.api.nvim_buf_attach(buf, false, {
            on_lines = function()
                if buffers[buf] ~= state then
                    return true
                end

                if state.writing then
                    return
                end
                -- Also catches native clock/cancel/refile actions in hidden
                -- buffers, without relying on current-buffer TextChanged events.
                queue(buf)
            end,
            on_reload = function()
                if buffers[buf] ~= state then
                    return true
                end

                state.tick = nil
                queue(buf)
            end,
            on_detach = function()
                if buffers[buf] == state then
                    forget(buf)
                    vim.schedule(update_timer)
                end
            end,
        })
    end
    M.refresh(buf)
end

function M.update()
    local buf = vim.api.nvim_get_current_buf()

    if not supported(buf) then
        vim.notify("Open an Org document to update time cookies.", vim.log.levels.WARN, { title = "Orgmode" })

        return
    end

    attach(buf)
    M.refresh(buf, true)
end

local function highlights()
    vim.api.nvim_set_hl(0, "OrgClockTotal", { default = true, link = "Special" })
    vim.api.nvim_set_hl(0, "OrgClockTotalActive", { default = true, link = "DiagnosticOk" })
end

function M.setup()
    highlights()
    local group = vim.api.nvim_create_augroup("OrgClockTotals", { clear = true })
    vim.api.nvim_create_user_command("OrgClockUpdate", M.update, {
        desc = "Org: Recalculate marked subtree times",
        force = true,
    })
    vim.api.nvim_create_autocmd({ "FileType", "BufEnter", "BufWinEnter" }, {
        group = group,
        callback = function(ev)
            vim.schedule(function()
                if vim.api.nvim_buf_is_valid(ev.buf) then
                    attach(ev.buf)
                end
            end)
        end,
    })
    vim.api.nvim_create_autocmd("InsertLeave", {
        group = group,
        callback = function(ev)
            queue(ev.buf)
        end,
    })
    vim.api.nvim_create_autocmd({ "WinClosed", "BufWinLeave", "FocusGained" }, {
        group = group,
        callback = function()
            vim.schedule(function()
                for buf in pairs(buffers) do
                    if supported(buf) and #vim.fn.win_findbuf(buf) > 0 then
                        M.refresh(buf)
                    end
                end

                update_timer()
            end)
        end,
    })
    vim.api.nvim_create_autocmd({ "BufUnload", "BufDelete", "BufWipeout" }, {
        group = group,
        callback = function(ev)
            forget(ev.buf)
            update_timer()
        end,
    })
    vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = highlights })
    vim.api.nvim_create_autocmd("VimLeavePre", {
        group = group,
        callback = function()
            for buf in pairs(buffers) do
                forget(buf)
            end

            update_timer()
        end,
    })

    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if supported(buf) then
            -- Plugin setup can run inside FileType/BufRead. Wait until the
            -- read finishes so Neovim does not clear 'modified' after our edit.
            vim.schedule(function()
                if vim.api.nvim_buf_is_valid(buf) then
                    attach(buf)
                end
            end)
        end
    end
end

return M
