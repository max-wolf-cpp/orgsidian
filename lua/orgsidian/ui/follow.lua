local M = {}
local paths = require("orgsidian.paths")
local vaults = require("orgsidian.vault")

---One debounced subscription per panel. Tool windows preserve the last editor
---context; cursor movement queries the current graph without rescanning files.
function M.start(state, update)
    local group = vim.api.nvim_create_augroup("OrgsidianPanel" .. state.buf, { clear = true })
    local generation, stopped, dirty = 0, false, false
    local function queue(changed)
        dirty = dirty or changed
        generation = generation + 1
        local request = generation
        vim.defer_fn(function()
            if stopped or request ~= generation or state.busy or not vim.api.nvim_win_is_valid(state.win) then
                return
            end

            if vim.api.nvim_get_current_tabpage() ~= vim.api.nvim_win_get_tabpage(state.win) then
                return
            end

            local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
            local root

            if
                vim.api.nvim_win_get_config(win).relative == ""
                and vim.bo[buf].buftype == ""
                and vim.tbl_contains({ "org", "markdown", "quarto" }, vim.bo[buf].filetype)
            then
                root = vaults.find_root(buf)
            end

            local switched = root
                and (
                    paths.canonical(root) ~= paths.canonical(state.root)
                    or paths.canonical(vim.api.nvim_buf_get_name(buf)) ~= paths.canonical(state.path)
                )

            if root then
                state.path, state.root = vim.api.nvim_buf_get_name(buf), root
                state.source_win, state.row = win, vim.api.nvim_win_get_cursor(win)[1] - 1
            end

            local rescan = dirty
                or (
                    root
                    and (
                        not state.graph
                        or paths.canonical(state.graph.root) ~= paths.canonical(root)
                        or not state.graph.documents[paths.canonical(state.path)]
                    )
                )
            dirty = false

            if switched then
                require("orgsidian.ui.workspace").prepare(buf)
                vim.b[state.buf].orgsidian_source = state.path
                require("orgsidian.ui.workspace").panel_changed(state)
            end

            update(rescan)
        end, changed and 250 or 100)
    end

    vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "BufFilePost", "CursorMoved", "CursorMovedI" }, {
        group = group,
        callback = function()
            queue(false)
        end,
    })
    vim.api.nvim_create_autocmd({
        "TextChanged",
        "TextChangedI",
        "BufWritePost",
        "BufFilePost",
        "BufDelete",
        "FileChangedShellPost",
        "FocusGained",
    }, {
        group = group,
        callback = function(ev)
            -- Panel URIs retain the source extension. With a vault cwd they
            -- can resolve to that vault, so our own rendering must never be
            -- treated as a document edit. FocusGained still checks disk edits.
            if ev.event ~= "FocusGained" and (ev.buf == state.buf or vim.bo[ev.buf].buftype ~= "") then
                return
            end

            local path = vim.api.nvim_buf_get_name(ev.buf)

            if
                ev.event == "FocusGained"
                or (path:lower():match("%.org$") or path:lower():match("%.md$") or path:lower():match("%.qmd$"))
                    and paths.canonical(vaults.find_root_for_path(path) or "") == paths.canonical(state.root)
            then
                queue(true)
            end
        end,
    })

    return function()
        stopped = true
        vim.api.nvim_del_augroup_by_id(group)
    end
end

return M
