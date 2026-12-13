local M = {}
local active = {}

---Check dependencies and configure the plugins whose options were supplied.
---@param opts? orgsidian.Config
---@return boolean success
function M.setup(opts)
    require("orgsidian.config").setup(opts)

    local options = require("orgsidian.config").options
    local available, message = require("orgsidian.dependencies").check(options)
    if not available then
        vim.notify(message, vim.log.levels.ERROR, { title = "Orgsidian" })
        return false
    end

    local obsidian = require("orgsidian.workspace.obsidian")

    for _, name in ipairs({ "orgmode", "obsidian" }) do
        if options[name] and (name ~= "obsidian" or not obsidian.manages(options.obsidian)) then
            if name == "orgmode" then
                require("orgsidian.workspace.org").restore_baseline()
            end

            -- Native setup may mutate options; isolate it from our stored copy too.
            local plugin_options = vim.deepcopy(options[name])
            local ok, err = pcall(require(name).setup, plugin_options)

            if not ok then
                vim.notify(
                    ("Orgsidian could not configure %s:\n%s"):format(name, tostring(err)),
                    vim.log.levels.ERROR,
                    { title = "Orgsidian" }
                )
                return false
            end
        end
    end

    local configured, error_message = require("orgsidian.plugins").setup(options.plugins)
    if not configured then
        vim.notify(error_message, vim.log.levels.ERROR, { title = "Orgsidian" })
        return false
    end

    require("orgsidian.workspace.controller").setup(options)
    for _, name in ipairs({ "orgmode", "obsidian" }) do
        active[name] = active[name] or options[name] ~= nil
    end

    local relationships = active.orgmode and active.obsidian

    if relationships then
        require("orgsidian.navigation").setup()
    end

    require("orgsidian.ui").setup(options.ui, relationships)

    if active.orgmode then
        require("orgsidian.formatter").setup()
        require("orgsidian.clock_totals").setup()

        local styled, visual_error = require("orgsidian.visual").setup(options.visual)
        if not styled then
            vim.notify(visual_error, vim.log.levels.ERROR, { title = "Orgsidian" })

            return false
        end
    end

    return true
end

return M
