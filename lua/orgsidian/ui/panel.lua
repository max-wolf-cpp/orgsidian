local M = {}
local namespace = vim.api.nvim_create_namespace("orgsidian.panel")
local view

local function relative(path, root)
    return vim.fs.relpath(root, path) or path
end

local function state_highlight(object)
    if object.state == "TODO" then
        return "@org.keyword.todo"
    end

    if object.state == "DONE" then
        return "@org.keyword.done"
    end

    return "@org.keyword.face." .. object.state
end

local function metadata(object, root)
    local parts = { relative(object.path, root) .. ":" .. (object.row + 1) }

    if object.project then
        table.insert(parts, 1, object.project)
    end

    if object.scheduled then
        parts[#parts + 1] = "Scheduled: " .. object.scheduled
    end

    if object.deadline then
        parts[#parts + 1] = "Deadline: " .. object.deadline
    end

    return "    " .. table.concat(parts, "  ·  ")
end

local function task_label(object)
    local priority = object.priority and (" [#" .. object.priority .. "]") or ""

    return "  " .. (object.state or "Org") .. priority .. "  " .. object.title
end

local function put(state, lines, highlights, text, group, object, row)
    lines[#lines + 1] = text

    if group then
        highlights[#highlights + 1] = { #lines - 1, group }
    end

    if object then
        state.rows[#lines] = { object = object, row = row or object.row }
    end
end

local function render(state, context, graph, error_message)
    if view ~= state or not vim.api.nvim_buf_is_valid(state.buf) then
        return
    end

    local lines, highlights = {}, {}
    local selected = state.selection
        or state.win
            and vim.api.nvim_win_is_valid(state.win)
            and state.rows[vim.api.nvim_win_get_cursor(state.win)[1]]
    state.selection = not context and selected or nil
    state.rows = {}
    local function add(text, group, object, row)
        put(state, lines, highlights, text, group, object, row)
    end
    add(relative(state.path, state.root), "Title")

    if context and context.subject.kind ~= "file" then
        add(context.subject.title, "Special")
    end
    add("Vault: " .. vim.fs.basename(state.root) .. "  ·  Enter: open  r: refresh  q: close", "Comment")
    add("Task: t state  p priority  s schedule  d deadline", "Comment")
    add("")

    if error_message then
        add(error_message, "DiagnosticError")
    elseif not context then
        add("Indexing vault…", "DiagnosticInfo")
    else
        if context.subject.state then
            add("CURRENT TASK", "Title")
            add(task_label(context.subject), state_highlight(context.subject), context.subject)
            add(metadata(context.subject, state.root), "Comment", context.subject)
            add("")
        end
        add(
            ("%d %s  ·  %d %s  ·  %d unresolved"):format(
                #context.tasks,
                #context.tasks == 1 and "task" or "tasks",
                #context.documents,
                #context.documents == 1 and "document" or "documents",
                #context.issues
            ),
            "Special"
        )
        local function objects(title, entries)
            if #entries == 0 then
                return
            end
            add("")
            add(title, "Title")

            for _, entry in ipairs(entries) do
                local object = entry.object
                add(task_label(object), object.state and state_highlight(object) or "Normal", object)
                add(metadata(object, state.root), "Comment", object)
                local scopes, seen = {}, {}

                for _, relation in ipairs(entry.relations) do
                    local scope = relation.scope

                    if not seen[scope.key] then
                        seen[scope.key] = true
                        scopes[#scopes + 1] = scope.kind == "file" and "whole file"
                            or scope.kind == "block" and (relation.heading.title .. " · " .. scope.title)
                            or scope.title
                    end
                end
                add("    Here: " .. table.concat(scopes, " · "), "Comment", object)
            end
        end
        objects("RELATED TASKS", context.tasks)
        objects("RELATED ORG OBJECTS", context.objects)

        if #context.documents > 0 then
            add("")
            add("RELATED DOCUMENTS", "Title")

            for _, group in ipairs(context.documents) do
                add("  " .. relative(group.object.path, state.root), "Directory", group.object)

                for _, entry in ipairs(group.entries) do
                    local object = entry.object
                    local label = object.kind == "file" and "whole file" or object.title
                    add("    ↳ " .. label, "Normal", object)
                end
            end
        end

        if #context.issues > 0 then
            add("")
            add("UNRESOLVED LINKS", "DiagnosticWarn")

            for _, issue in ipairs(context.issues) do
                local object = graph.objects[issue.source]
                local label = issue.reason == "missing" and "Missing"
                    or ("Ambiguous: " .. #issue.candidates .. " targets")
                add("  " .. label .. " · " .. issue.reference.raw, "DiagnosticWarn", object, issue.reference.row)
                add(
                    "    " .. relative(object.path, state.root) .. ":" .. (issue.reference.row + 1),
                    "Comment",
                    object,
                    issue.reference.row
                )
            end
        end

        if #context.tasks + #context.documents + #context.objects + #context.issues == 0 then
            add("No related objects found.", "Comment")
        end

        if #graph.errors > 0 then
            add("")
            add("INDEX WARNINGS", "DiagnosticWarn")

            for _, failure in ipairs(graph.errors) do
                add("  " .. relative(failure.path, state.root), "DiagnosticWarn")
                add("    " .. failure.message:gsub("[\r\n]+", " "), "Comment")
            end
        end
        add("")
        add("Follows the editor · native Org actions · changes stay unsaved", "Comment")
    end

    vim.bo[state.buf].modifiable = true
    vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
    vim.api.nvim_buf_clear_namespace(state.buf, namespace, 0, -1)

    for _, item in ipairs(highlights) do
        vim.api.nvim_buf_set_extmark(state.buf, namespace, item[1], 0, { end_row = item[1] + 1, hl_group = item[2] })
    end

    vim.bo[state.buf].modifiable = false
    state.context, state.graph = context, graph
    vim.b[state.buf].orgsidian_ready = context ~= nil or error_message ~= nil

    if selected and vim.api.nvim_win_is_valid(state.win) then
        for row = 1, #lines do
            local entry = state.rows[row]
            local a, b = selected.object, entry and entry.object

            if
                b
                and a.path == b.path
                and (a.id and a.id == b.id or not a.id and a.kind == b.kind and a.title == b.title)
            then
                vim.api.nvim_win_set_cursor(state.win, { row, 0 })
                break
            end
        end
    end
end

local function refresh(state)
    local index = require("orgsidian.index")

    if state.index_root ~= state.root then
        if state.unsubscribe then
            state.unsubscribe()
        end

        state.index_root = state.root
        state.unsubscribe = index.subscribe(state.root, function(graph, err)
            if view ~= state then
                return
            end

            state.scanning = false

            if not graph then
                render(state, nil, nil, err)

                return
            end

            local context, failure = require("orgsidian.context").query(graph, state.path, state.row)
            render(state, context, graph, failure)
        end)
    end

    state.scanning = true
    render(state)
    index.scan(state.root)
end

local function task_action(state, action)
    if state.busy or state.scanning then
        return
    end

    local entry = state.rows[vim.api.nvim_win_get_cursor(state.win)[1]]

    if not entry or not entry.object.state then
        vim.notify("Select a task row first.", vim.log.levels.INFO, { title = "Orgsidian" })

        return
    end

    state.busy = true
    require("orgsidian.ui.actions").run(entry.object, action, function(err)
        state.busy = false

        if err then
            vim.notify(err, vim.log.levels.WARN, { title = "Orgsidian" })
        end

        if view == state and vim.api.nvim_buf_is_valid(state.buf) then
            refresh(state)
        end
    end)
end

local function close()
    local state = view

    if state and state.win and vim.api.nvim_win_is_valid(state.win) then
        local normal_windows = 0

        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(vim.api.nvim_win_get_tabpage(state.win))) do
            if vim.api.nvim_win_get_config(win).relative == "" then
                normal_windows = normal_windows + 1
            end
        end

        if state.mode == "split" and normal_windows == 1 then
            vim.api.nvim_win_call(state.win, function()
                vim.cmd.enew({ bang = true })
            end)
        else
            vim.api.nvim_win_close(state.win, true)
        end
    end
end

local function open_entry()
    local state = view

    if not state then
        return
    end

    local entry = state.rows[vim.api.nvim_win_get_cursor(0)[1]]

    if not entry then
        return
    end

    local target_buf = require("orgsidian.paths").loaded_buffer(entry.object.path)

    if not vim.uv.fs_stat(entry.object.path) and not (target_buf and vim.bo[target_buf].modified) then
        vim.notify("Target no longer exists. Refresh the panel with r.", vim.log.levels.WARN, { title = "Orgsidian" })

        return
    end

    local win = state.source_win

    if
        not vim.api.nvim_win_is_valid(win)
        or vim.api.nvim_win_get_config(win).relative ~= ""
        or vim.bo[vim.api.nvim_win_get_buf(win)].buftype ~= ""
    then
        vim.notify(
            "Source editor window is closed. Reopen the panel from a document.",
            vim.log.levels.WARN,
            { title = "Orgsidian" }
        )

        return
    end

    if state.mode == "float" then
        close()
    end

    vim.api.nvim_set_current_win(win)
    local ok, err = pcall(function()
        vim.cmd("normal! m'")
        vim.cmd.edit(vim.fn.fnameescape(entry.object.path))
        vim.api.nvim_win_set_cursor(0, { entry.row + 1, 0 })
        vim.cmd("normal! zv")
    end)

    if not ok then
        vim.notify(tostring(err), vim.log.levels.WARN, { title = "Orgsidian" })
    end
end

function M.open(mode)
    if view and view.busy then
        vim.notify("Finish the current Org action first.", vim.log.levels.INFO, { title = "Orgsidian" })

        return
    end

    local buf = vim.api.nvim_get_current_buf()
    local source = view and buf == view.buf and view or nil
    local root = source and source.root or require("orgsidian.vault").find_root(buf)
    local path = source and source.path or vim.api.nvim_buf_get_name(buf)

    if
        not root
        or (
            not source
            and (
                vim.bo[buf].buftype ~= "" or not vim.tbl_contains({ "org", "markdown", "quarto" }, vim.bo[buf].filetype)
            )
        )
    then
        vim.notify(
            "Open an Org or Markdown document inside an Obsidian vault first.",
            vim.log.levels.WARN,
            { title = "Orgsidian" }
        )

        return
    end

    if not source then
        require("orgsidian.ui.workspace").prepare(buf)
    end

    local options = require("orgsidian.config").options.ui or {}
    local panel = options.panel or {}

    local state = {
        path = path,
        root = root,
        row = source and source.row or vim.api.nvim_win_get_cursor(0)[1] - 1,
        source_win = source and source.source_win or vim.api.nvim_get_current_win(),
        mode = mode or panel.mode or "float",
        rows = {},
    }
    close()
    state.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[state.buf].bufhidden = "wipe"
    vim.bo[state.buf].swapfile = false
    vim.bo[state.buf].filetype = "orgsidian-context"
    vim.b[state.buf].orgsidian_source = state.path
    vim.api.nvim_buf_set_name(state.buf, "orgsidian-context://" .. state.path)
    view = state

    if state.mode == "float" then
        local width = math.max(1, math.min(vim.o.columns - 4, math.floor(vim.o.columns * 0.85)))
        local height = math.max(1, math.min(vim.o.lines - 5, math.floor(vim.o.lines * 0.72)))
        state.win = vim.api.nvim_open_win(state.buf, true, {
            relative = "editor",
            style = "minimal",
            border = panel.border or "rounded",
            title = " Orgsidian ",
            title_pos = "center",
            width = width,
            height = height,
            row = math.max(0, math.floor((vim.o.lines - height - 2) / 2)),
            col = math.max(0, math.floor((vim.o.columns - width) / 2)),
        })
    else
        vim.cmd("botright split")
        state.win = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_buf(state.win, state.buf)
        vim.api.nvim_win_set_height(state.win, math.max(1, math.floor(vim.o.lines * 0.35)))
    end

    vim.wo[state.win].wrap, vim.wo[state.win].linebreak = true, true
    vim.wo[state.win].number, vim.wo[state.win].relativenumber = false, false
    vim.wo[state.win].foldenable, vim.wo[state.win].spell = false, false
    vim.wo[state.win].cursorline = true
    vim.keymap.set("n", "q", close, { buffer = state.buf, desc = "Org: Close context panel" })
    vim.keymap.set("n", "r", function()
        if not state.busy then
            refresh(state)
        end
    end, { buffer = state.buf, desc = "Org: Refresh context panel" })
    vim.keymap.set("n", "<CR>", open_entry, { buffer = state.buf, desc = "Org: Open related object" })

    for key, action in pairs({ t = "state", p = "priority", s = "scheduled", d = "deadline" }) do
        vim.keymap.set("n", key, function()
            task_action(state, action)
        end, { buffer = state.buf, desc = "Org: Change task " .. action .. " from context panel" })
    end

    local stop = require("orgsidian.ui.follow").start(state, function(rescan)
        if rescan then
            refresh(state)
        elseif state.graph and not state.scanning then
            local context, err = require("orgsidian.context").query(state.graph, state.path, state.row)

            if not state.context or not context or context.subject.key ~= state.context.subject.key then
                render(state, context, state.graph, err)
            end
        end
    end)
    vim.api.nvim_create_autocmd("BufWipeout", {
        buffer = state.buf,
        once = true,
        callback = function()
            stop()

            if state.unsubscribe then
                state.unsubscribe()
            end

            if view == state then
                view = nil
            end
        end,
    })
    require("orgsidian.ui.workspace").panel_changed(state)
    refresh(state)
end

return M
