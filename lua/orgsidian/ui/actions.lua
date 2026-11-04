local M = {}
local paths = require("orgsidian.paths")

local methods = {
    state = "todo_next_state",
    priority = "set_priority",
    scheduled = "org_schedule",
    deadline = "org_deadline",
}

local function locate(file, object)
    local matches = {}

    for _, headline in ipairs(file:get_headlines_including_archived()) do
        local same

        if object.id then
            same = headline:get_property("ID", false) == object.id
        elseif object.custom_id then
            same = headline:get_property("CUSTOM_ID", false) == object.custom_id
        else
            same = headline:get_title() == object.title
        end

        if same then
            matches[#matches + 1] = headline
        end
    end
    assert(#matches == 1, "Task changed or is ambiguous. Refresh the panel; use an Org ID for duplicate titles.")
    assert(matches[1]:get_todo(), "This heading is no longer a task. Refresh the panel.")

    return matches[1]
end

---Run native mappings in a hidden editor, like Orgmode's agenda remote edit.
---Keep the real buffer and its unsaved changes; unlike agenda, do not write or
---wipe it on completion. Native calendar/capture promises retain their context.
function M.run(object, action, callback)
    assert(methods[action], "Unknown task action")
    local previous = vim.api.nvim_get_current_win()
    local win, buf, old_hidden, old_temporary, cleanup
    local finished = false
    local function finish(err)
        if finished then
            return
        end
        finished = true

        if win and vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_win_close(win, true)
        end

        if old_hidden and buf and vim.api.nvim_buf_is_valid(buf) then
            vim.bo[buf].bufhidden = old_hidden
            vim.b[buf].org_tmp_edit_window = old_temporary
        end

        if win and vim.api.nvim_win_is_valid(previous) then
            vim.api.nvim_set_current_win(previous)
        end

        if cleanup then
            local ok, failure = pcall(cleanup)

            if not ok then
                err = err or failure
            end
        end

        callback(err and tostring(err):gsub("^[^\n]-:%d+: ", "") or nil)
    end

    local function complete(err)
        -- Calendar disposal first returns to its previous editor window.
        vim.schedule(function()
            finish(err)
        end)
    end

    local ok, result = pcall(function()
        buf = paths.loaded_buffer(object.path)

        assert(vim.uv.fs_stat(object.path) or (buf and vim.bo[buf].modified), "Task file no longer exists.")
        buf = buf or vim.fn.bufadd(object.path)
        vim.fn.bufload(buf)

        assert(vim.bo[buf].modifiable and not vim.bo[buf].readonly, "Task file is read-only.")

        old_hidden, old_temporary = vim.bo[buf].bufhidden, vim.b[buf].org_tmp_edit_window
        vim.bo[buf].bufhidden = "hide"
        vim.b[buf].org_tmp_edit_window = true

        win = vim.api.nvim_open_win(buf, true, {
            relative = "editor",
            width = 1,
            height = 2,
            row = 0,
            col = 0,
            style = "minimal",
            focusable = false,
            hide = true,
        })

        if not vim.bo[buf].modified then
            vim.cmd.checktime(buf)
        end
        -- A host can select the target vault and return a cleanup callback
        -- retained until native calendars/capture prompts have completed.
        local backend
        backend, cleanup = require("orgsidian.ui.workspace").backend(buf)
        local file = backend.files:load_file_sync(object.path)

        assert(file, "Cannot load task file.")
        file:reload_sync()

        local headline = locate(file, object)
        vim.api.nvim_win_set_cursor(win, { headline:get_range().start_line, 0 })

        return backend.org_mappings[methods[action]](backend.org_mappings)
    end)

    if not ok then
        complete(result)
    else
        require("orgmode.utils.promise").resolve(result):next(function()
            complete()
        end, complete)
    end
end

return M
