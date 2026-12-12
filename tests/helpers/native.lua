local M = {}

---Boot real dependencies without loading the user's configuration or downloads.
function M.setup(options)
    local installed = vim.fs.joinpath(vim.fn.stdpath("data"), "lazy")
    local workspaces = {}
    local agenda = {}

    for index, root in ipairs(options.vaults) do
        workspaces[#workspaces + 1] = { name = "Vault " .. index, path = root, strict = true }
        agenda[#agenda + 1] = vim.fs.joinpath(root, "**/*.org")
    end

    vim.opt.rtp:prepend(vim.fs.joinpath(installed, "lazy.nvim"))

    require("lazy").setup({
        {
            dir = options.plugin_dir,
            name = "orgsidian",
            dependencies = {
                "obsidian-nvim/obsidian.nvim",
                "nvim-orgmode/orgmode",
            },
            opts = {
                ui = options.ui,
                visual = options.visual,
                formatter = options.formatter,
                orgmode = vim.tbl_deep_extend("force", {
                    org_agenda_files = agenda,
                    org_startup_folded = "showeverything",
                    org_todo_keywords = { "TODO", "DOING", "BLOCKED", "|", "DONE", "CANCELLED" },
                    win_border = "rounded",
                }, options.orgmode or {}),
                obsidian = {
                    workspaces = not options.managed and workspaces or nil,
                    legacy_commands = false,
                    ui = { enable = false },
                    frontmatter = { enabled = false },
                },
            },
        },
    }, {
        root = installed,
        lockfile = vim.fs.joinpath(options.runtime, "lazy-lock.json"),
        install = { missing = false },
        checker = { enabled = false },
        change_detection = { enabled = false },
        readme = { enabled = false },
        performance = { cache = { enabled = false }, rtp = { reset = false } },
    })
end

return M
