local M = {}

---@class orgsidian.AnnotationOptions
---@field mode? "line"|"block"|"off"
---@field position? "after"|"below"
---@field gap? integer
---@field max_items? integer
---@field max_title_width? integer
---@field block_width? integer

---@class orgsidian.PanelOptions
---@field mode? "float"|"split"
---@field border? string|table

---@alias orgsidian.ActionCleanup fun()

---@class orgsidian.UIOptions
---@field annotations? orgsidian.AnnotationOptions
---@field panel? orgsidian.PanelOptions
---@field prepare? fun(buf: integer)
---@field org_backend? fun(buf: integer): table, orgsidian.ActionCleanup?

M.annotations = {
    mode = "line",
    position = "below",
    gap = 4,
    max_items = 2,
    max_title_width = 48,
    block_width = 80,
}

---@param options? orgsidian.UIOptions
function M.validate(options)
    vim.validate("opts.ui", options, "table", true)
    options = options or {}

    vim.validate("opts.ui.prepare", options.prepare, "function", true)
    vim.validate("opts.ui.org_backend", options.org_backend, "function", true)
    vim.validate("opts.ui.annotations", options.annotations, "table", true)
    vim.validate("opts.ui.panel", options.panel, "table", true)

    local annotations = vim.tbl_extend("force", M.annotations, options.annotations or {})

    assert(vim.tbl_contains({ "line", "block", "off" }, annotations.mode), "Orgsidian annotations: invalid mode")
    assert(vim.tbl_contains({ "after", "below" }, annotations.position), "Orgsidian annotations: invalid position")

    for name, minimum in pairs({ gap = 0, max_items = 1, max_title_width = 4, block_width = 8 }) do
        local value = annotations[name]

        assert(
            type(value) == "number" and value % 1 == 0 and value >= minimum and value < math.huge,
            "Orgsidian annotations: invalid " .. name
        )
    end

    local panel = options.panel or {}

    assert(panel.mode == nil or vim.tbl_contains({ "float", "split" }, panel.mode), "Orgsidian panel: invalid mode")
    vim.validate("opts.ui.panel.border", panel.border, { "string", "table" }, true)
end

return M
