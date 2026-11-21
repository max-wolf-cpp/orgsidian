local M = {}

---A nonempty sequence replaces a value; an empty override clears an existing
---sequence but leaves a map's unspecified keys inherited from the baseline.
local function sequence(value)
    return vim.islist(value) and not vim.tbl_isempty(value)
end

---@param baseline table
---@param overrides table
---@return table
function M.options(baseline, overrides)
    if sequence(baseline) or sequence(overrides) then
        return vim.deepcopy(overrides)
    end

    local result = vim.deepcopy(baseline)

    for key, value in pairs(overrides) do
        if type(value) == "table" and type(baseline[key]) == "table" then
            result[key] = M.options(baseline[key], value)
        else
            result[key] = vim.deepcopy(value)
        end
    end

    return result
end

return M
