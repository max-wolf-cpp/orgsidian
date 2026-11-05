local M = {}

---@class orgsidian.AgendaVisualOptions
---@field overdue? string|false
---@field hint? string|false
---@field filter? string|false
---@field now? string|false

---@class orgsidian.CheckboxVisualOptions
---@field symbols? table<string, string[]>
---@field concealcursor? boolean

---@class orgsidian.OrgVisualOptions
---@field conceallevel? integer
---@field concealcursor? string

---@class orgsidian.VisualOptions
---@field highlights? table<string, vim.api.keyset.highlight>|fun(): table<string, vim.api.keyset.highlight>
---@field agenda? orgsidian.AgendaVisualOptions|false
---@field checkboxes? orgsidian.CheckboxVisualOptions|false
---@field org? orgsidian.OrgVisualOptions

M.agenda = {
    overdue = "@org.agenda.deadline.overdue",
    hint = "@org.agenda.hint",
    filter = "@org.agenda.filter",
    now = "@org.agenda.now",
}

function M.highlights(values)
    vim.validate("visual highlights", values, "table")

    for group, definition in pairs(values) do
        assert(type(group) == "string" and group ~= "", "Visual highlight names must be nonempty strings")
        vim.validate("highlight " .. group, definition, "table")
    end
end

function M.validate(options)
    vim.validate("opts.visual", options, "table", true)
    options = options or {}

    vim.validate("opts.visual.highlights", options.highlights, { "table", "function" }, true)

    if type(options.highlights) == "table" then
        M.highlights(options.highlights)
    end

    for _, name in ipairs({ "agenda", "checkboxes" }) do
        assert(
            options[name] == nil or options[name] == false or type(options[name]) == "table",
            "opts.visual." .. name .. " must be a table or false"
        )
    end

    for role in pairs(M.agenda) do
        local value = options.agenda and options.agenda[role]

        assert(value == nil or value == false or type(value) == "string" and value ~= "", "Invalid agenda " .. role)
    end

    local checkboxes = options.checkboxes or {}
    vim.validate("opts.visual.checkboxes.concealcursor", checkboxes.concealcursor, "boolean", true)
    vim.validate("opts.visual.checkboxes.symbols", checkboxes.symbols, "table", true)

    for state, symbol in pairs(checkboxes.symbols or {}) do
        assert(vim.tbl_contains({ "todo", "done", "half" }, state), "Unknown checkbox state: " .. tostring(state))
        assert(
            type(symbol) == "table"
                and type(symbol[1]) == "string"
                and symbol[1] ~= ""
                and type(symbol[2]) == "string"
                and symbol[2] ~= "",
            "Checkbox " .. state .. " must contain a symbol and highlight group"
        )
    end

    vim.validate("opts.visual.org", options.org, "table", true)
    local org = options.org or {}

    assert(
        org.conceallevel == nil
            or type(org.conceallevel) == "number"
                and org.conceallevel % 1 == 0
                and org.conceallevel >= 0
                and org.conceallevel <= 3,
        "opts.visual.org.conceallevel must be an integer from 0 to 3"
    )
    vim.validate("opts.visual.org.concealcursor", org.concealcursor, "string", true)

    if org.concealcursor then
        assert(not org.concealcursor:find("[^nvic]"), "Invalid visual.org.concealcursor flags")
    end
end

return M
