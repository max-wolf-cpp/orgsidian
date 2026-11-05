local M = {}
local options = {}
local managed = {}

local function apply_highlights()
    if options.agenda then
        local defaults = {
            ["@org.agenda.deadline.overdue"] = "@org.agenda.deadline",
            ["@org.agenda.hint"] = "Comment",
            ["@org.agenda.filter"] = "Special",
            ["@org.agenda.now"] = "@org.agenda.time_grid",
        }

        for group, target in pairs(defaults) do
            vim.api.nvim_set_hl(0, group, { default = true, link = target })
        end
    end

    local highlights = options.highlights or {}

    if type(highlights) == "function" then
        highlights = highlights()
    end

    require("orgsidian.visual.options").highlights(highlights)

    for group, state in pairs(managed) do
        if highlights[group] == nil then
            local current = vim.api.nvim_get_hl(0, { name = group, link = true, create = false })

            if vim.deep_equal(current, state.applied) then
                vim.api.nvim_set_hl(0, group, state.previous)
            end

            managed[group] = nil
        end
    end

    for group, definition in pairs(highlights) do
        local state = managed[group]
            or {
                previous = vim.api.nvim_get_hl(0, { name = group, link = true, create = false }),
            }

        vim.api.nvim_set_hl(0, group, vim.deepcopy(definition))
        state.applied = vim.api.nvim_get_hl(0, { name = group, link = true, create = false })
        managed[group] = state
    end
end

function M.setup(config)
    options = vim.deepcopy(config or {})

    local ok, err = pcall(function()
        require("orgsidian.visual.agenda").setup(options.agenda)
        require("orgsidian.visual.checkboxes").setup(options.checkboxes)
        require("orgsidian.visual.org").setup(options.org)
        apply_highlights()
    end)

    if not ok then
        return false, "Orgsidian could not configure visuals:\n" .. tostring(err)
    end

    local group = vim.api.nvim_create_augroup("OrgsidianVisuals", { clear = true })

    vim.api.nvim_create_autocmd("ColorScheme", {
        group = group,
        callback = function()
            -- Theme changes supply a new baseline for later removal of overrides.
            managed = {}
            local applied, failure = pcall(apply_highlights)

            if not applied then
                vim.notify("Orgsidian highlights: " .. tostring(failure), vim.log.levels.ERROR, { title = "Orgsidian" })
            end
        end,
        desc = "Reapply configured Orgsidian highlights after a theme change",
    })

    return true
end

return M
