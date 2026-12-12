local M = {}

---Hosts can prepare native workspaces without coupling the UI to a manager.
function M.prepare(buf)
    local options = require("orgsidian.config").options.ui or {}

    if options.prepare then
        options.prepare(buf)
    end
end

---The native instance is sufficient for standalone task actions. A host with
---per-vault controllers may return the target vault's backend instead.
function M.backend(buf)
    local options = require("orgsidian.config").options.ui or {}

    if options.org_backend then
        return options.org_backend(buf)
    end

    return require("orgsidian.workspace.org").backend(buf)
end

function M.panel_changed(state)
    local title = "Orgsidian · " .. vim.fs.basename(state.path)
    vim.wo[state.win].winbar = title:gsub("%%", "%%%%")

    vim.api.nvim_exec_autocmds("User", {
        pattern = "OrgsidianPanelChanged",
        modeline = false,
        data = { buf = state.buf, win = state.win, source = state.path },
    })
end

return M
