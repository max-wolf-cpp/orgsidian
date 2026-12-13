local M = {}
local workspace = require("orgsidian.workspace")
local vaults = require("orgsidian.vault")
local org = require("orgsidian.workspace.org")
local obsidian = require("orgsidian.workspace.obsidian")
local org_enabled = false
local obsidian_managed = false

local function enter(buf, event)
    if vim.bo[buf].buftype ~= "" then
        if event == "BufEnter" then
            org.sync(buf)
        end

        return
    end

    local ft = vim.bo[buf].filetype
    local note = ft == "markdown" or ft == "quarto"
    local document = (org_enabled and (event == "BufReadPre" or ft == "org" or note)) or (obsidian_managed and note)

    if not document and event ~= "BufEnter" then
        return
    end

    if vim.b[buf].orgmode_workspace ~= nil then
        org.sync(buf)

        return
    end

    local context = document and workspace.for_buffer(buf) or nil

    -- Viewing an untrusted config can open another window during resolution.
    if vim.api.nvim_get_current_buf() ~= buf then
        return
    end

    org.activate(context)
    obsidian.enter(buf, context, event)
end

function M.reload(buf)
    buf = buf or vim.api.nvim_get_current_buf()
    local root = vaults.find_root(buf)

    if not root then
        vim.notify("Open a vault document before reloading its settings.", vim.log.levels.WARN, { title = "Orgsidian" })

        return false
    end

    local context = workspace.reload(root)

    if vim.api.nvim_get_current_buf() == buf then
        org.activate(context)
        obsidian.enter(buf, context, "reload")
    end

    return context.status == "loaded" or context.status == "missing"
end

function M.setup(options)
    if options.orgmode then
        org.setup()
        org_enabled = true
    end

    obsidian_managed = obsidian.manages(options.obsidian)
    obsidian.setup(obsidian_managed)
    local group = vim.api.nvim_create_augroup("OrgsidianWorkspace", { clear = true })

    vim.api.nvim_create_autocmd({ "BufEnter", "FileType", "BufFilePost", "DirChanged" }, {
        group = group,
        callback = function(event)
            enter(event.event == "DirChanged" and vim.api.nvim_get_current_buf() or event.buf, event.event)
        end,
    })

    if org_enabled then
        vim.api.nvim_create_autocmd("BufReadPre", {
            group = group,
            pattern = { "*.org", "*.org_archive" },
            callback = function(event)
                enter(event.buf, event.event)
            end,
        })
    end

    enter(vim.api.nvim_get_current_buf(), "setup")
end

return M
