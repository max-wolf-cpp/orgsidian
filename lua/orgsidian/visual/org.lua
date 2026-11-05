local M = {}
local options = {}
local windows = {}

local function restore(win)
    local state = windows[win]
    windows[win] = nil

    if not state or not vim.api.nvim_win_is_valid(win) then
        return
    end

    for name, value in pairs(state.values) do
        if vim.api.nvim_get_option_value(name, { win = win }) == value then
            vim.api.nvim_set_option_value(name, state.previous[name], { win = win })
        end
    end
end

local function update()
    for win in pairs(windows) do
        local buf = vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win)

        if not buf or windows[win].buf ~= buf or vim.bo[buf].filetype ~= "org" then
            restore(win)
        end
    end

    for _, win in ipairs(vim.api.nvim_list_wins()) do
        local buf = vim.api.nvim_win_get_buf(win)

        if vim.bo[buf].filetype == "org" and vim.bo[buf].buftype == "" and not vim.tbl_isempty(options) then
            local state = windows[win] or { buf = buf, previous = {}, values = {} }
            windows[win] = state

            for name, value in pairs(options) do
                if state.previous[name] == nil then
                    state.previous[name] = vim.api.nvim_get_option_value(name, { win = win })
                end

                vim.api.nvim_set_option_value(name, value, { win = win })
                state.values[name] = value
            end
        end
    end
end

function M.setup(config)
    for win in pairs(windows) do
        restore(win)
    end

    -- Only the supported window options are applied; other editor options stay
    -- under the user's/native ftplugin's control.
    options = {}

    for _, name in ipairs({ "conceallevel", "concealcursor" }) do
        if config and config[name] ~= nil then
            options[name] = config[name]
        end
    end

    local group = vim.api.nvim_create_augroup("OrgsidianOrgVisuals", { clear = true })

    vim.api.nvim_create_autocmd({ "FileType", "BufWinEnter", "WinEnter", "WinClosed" }, {
        group = group,
        callback = update,
        desc = "Apply configured Org conceal options to document windows",
    })

    update()
end

return M
