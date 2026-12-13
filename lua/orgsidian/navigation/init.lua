local M = {}
local links = require("orgsidian.link")

local org_wrappers = setmetatable({}, { __mode = "k" })
local definition_wrapper
local command_wrapper
local enabled = false

---@class orgsidian.NavigationConfig
---@field org_files? fun(buf: integer, root: string): OrgFiles
---@field prepare_markdown? fun(buf: integer)

function M.validate(options)
    vim.validate("opts.navigation", options, "table", true)

    if not options then
        return
    end

    vim.validate("opts.navigation.org_files", options.org_files, "function", true)
    vim.validate("opts.navigation.prepare_markdown", options.prepare_markdown, "function", true)
end

local function warn(message)
    vim.notify(message, vim.log.levels.WARN, { title = "Orgsidian" })
end

M.resolve = require("orgsidian.navigation.resolve").resolve

local function jump(location, source_win, source_buf, strategy)
    if not vim.api.nvim_win_is_valid(source_win) or vim.api.nvim_win_get_buf(source_win) ~= source_buf then
        return
    end

    vim.api.nvim_set_current_win(source_win)

    local ok, err = pcall(function()
        vim.cmd("normal! m'")
        require("obsidian.api").open_note({
            filename = vim.uri_to_fname(location.uri),
            lnum = location.range.start.line + 1,
            col = 1,
        }, strategy)
        vim.cmd("normal! zv")
    end)

    if not ok then
        warn(tostring(err))
    end
end

---@param locations lsp.Location[]
local function open(locations, strategy)
    local win = vim.api.nvim_get_current_win()
    local buf = vim.api.nvim_get_current_buf()

    if #locations == 1 then
        jump(locations[1], win, buf, strategy)
    elseif #locations > 1 then
        local function format_item(location)
            return vim.fn.fnamemodify(vim.uri_to_fname(location.uri), ":~:.") .. ":" .. (location.range.start.line + 1)
        end

        -- Org-to-Markdown navigation also works before native Obsidian setup.
        if not (Obsidian and Obsidian.opts) then
            vim.ui.select(locations, {
                prompt = "Orgsidian: Select link target",
                format_item = format_item,
            }, function(location)
                if location then
                    jump(location, win, buf, strategy)
                end
            end)

            return
        end

        local picker = require("obsidian.picker")

        picker.select(locations, {
            prompt = "Orgsidian: Select link target",
            format_item = format_item,
            preview_item = function(location)
                local preview = picker.preview_path(vim.uri_to_fname(location.uri))
                preview.pos = { location.range.start.line + 1, 0 }

                return preview
            end,
        }, function(choices)
            if choices and choices[1] then
                jump(choices[1], win, buf, strategy)
            end
        end)
    end
end

---Handle crossings before the native command deduplicates by filename, losing
---distinct headings in one Org file. Native Markdown links still use it.
function M.follow_markdown(strategy)
    local api = require("obsidian.api")
    local raw = api.cursor_link()
    local locations, err = M.resolve(raw and links.markdown(raw), "markdown")

    if locations == nil then
        return false
    end

    if err then
        warn(err)
    else
        local preferred = strategy and strategy ~= "" and strategy
            or (Obsidian and Obsidian.opts and Obsidian.opts.open_notes_in)

        open(locations, api.get_open_strategy(preferred or "current"))
    end

    return true
end

---Wrap the instance, keeping native dates, footnotes and Org-to-Org handlers.
---Hosts replacing a per-vault service can attach the replacement explicitly.
---@param service OrgLinks
function M.attach_org(service)
    if not enabled or service.follow == org_wrappers[service] then
        return
    end

    local follow = service.follow

    local function wrapper(self, raw)
        local locations, err = M.resolve(links.parse(raw), "org")

        if locations == nil then
            return follow(self, raw)
        end

        if err then
            warn(err)
        else
            open(locations)
        end

        return true
    end

    service.follow = wrapper
    org_wrappers[service] = wrapper
end

---Extend the existing obsidian-ls, without adding a client or replacing it.
function M.attach_obsidian()
    if not enabled then
        return
    end

    local definition = require("obsidian.lsp.handlers._definition")

    if definition.follow_link ~= definition_wrapper then
        local follow = definition.follow_link

        definition_wrapper = function(raw, callback, opts)
            local locations, err = M.resolve(links.markdown(raw), "markdown", opts and opts.bufnr)

            if locations == nil then
                return follow(raw, callback, opts)
            end

            if err then
                warn(err)
            end

            callback(nil, locations)
        end

        definition.follow_link = definition_wrapper
    end

    local command = require("obsidian.commands").commands.follow_link

    if command.func ~= command_wrapper then
        local follow = command.func

        command_wrapper = function(data)
            if M.follow_markdown(data.args) then
                return
            end

            return follow(data)
        end

        command.func = command_wrapper
    end
end

---Return fallback keys so Vim reports a short E447 outside a Lua callback.
function M.org_gf()
    local link = require("orgmode.org.links.hyperlink").at_cursor()

    if link then
        return "<cmd>lua require('orgmode').action('org_mappings.open_at_point')<cr>"
    end

    return "gf"
end

local function markdown_gf()
    if require("obsidian.api").cursor_link() then
        return "<cmd>Obsidian follow_link<cr>"
    end

    return "gf"
end

local function clear_mapping(buf)
    for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
        if mapping.lhs == "gf" and (mapping.callback == M.org_gf or mapping.callback == markdown_gf) then
            vim.keymap.del("n", "gf", { buffer = buf })

            return
        end
    end
end

local function attach_buffer(buf)
    local filetype = vim.bo[buf].filetype
    local supported = filetype == "org" or filetype == "markdown" or filetype == "quarto"

    if not supported or not require("orgsidian.vault").find_root(buf) then
        clear_mapping(buf)

        return
    end

    if filetype == "org" then
        local orgmode = require("orgmode")

        if not orgmode.is_setup_called or not orgmode.is_setup_called() then
            return
        end

        M.attach_org(orgmode.instance().links)
        vim.keymap.set("n", "gf", M.org_gf, {
            buffer = buf,
            expr = true,
            desc = "Org: Go to file/link (Orgsidian)",
        })
    elseif (filetype == "markdown" or filetype == "quarto") and Obsidian and Obsidian.opts then
        M.attach_obsidian()
        vim.keymap.set("n", "gf", markdown_gf, {
            buffer = buf,
            expr = true,
            desc = "Notes: Go to file/link (Orgsidian)",
        })
    end
end

function M.setup()
    enabled = true
    local group = vim.api.nvim_create_augroup("OrgsidianNavigation", { clear = true })

    vim.api.nvim_create_autocmd({ "FileType", "BufEnter" }, {
        group = group,
        callback = function(event)
            attach_buffer(event.buf)
        end,
        desc = "Attach Orgsidian navigation inside vaults",
    })

    if Obsidian and Obsidian.opts then
        M.attach_obsidian()
    end

    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) then
            attach_buffer(buf)
        end
    end
end

return M
