local M = {}

local required = {
    { module = "obsidian", plugin = "obsidian-nvim/obsidian.nvim" },
    { module = "orgmode", plugin = "nvim-orgmode/orgmode" },
}

---Load the required modules without configuring them.
---@return boolean available
---@return string? error
function M.check()
    local problems = {}

    for _, dependency in ipairs(required) do
        local ok, module = pcall(require, dependency.module)
        if not ok then
            -- Failed Lua loaders can leave a sentinel or partial module behind.
            package.loaded[dependency.module] = nil
            local detail = tostring(module):match("^[^\r\n]+") or "unknown error"
            problems[#problems + 1] = ("- %s: failed to load '%s' (%s)"):format(
                dependency.plugin,
                dependency.module,
                detail
            )
        elseif type(module) ~= "table" or type(module.setup) ~= "function" then
            problems[#problems + 1] = ("- %s: module '%s' does not provide setup()"):format(
                dependency.plugin,
                dependency.module
            )
        end
    end

    if #problems == 0 then
        return true
    end

    return false,
        "Orgsidian could not start. Required dependencies are unavailable:\n"
            .. table.concat(problems, "\n")
            .. "\nInstall or repair these plugins with your plugin manager, then call Orgsidian setup() again."
            .. "\nWith lazy.nvim, check :Lazy for installation or loading errors."
end

return M
