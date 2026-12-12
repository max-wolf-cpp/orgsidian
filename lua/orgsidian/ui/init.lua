local M = {}
local configured

local function warn(message)
    vim.notify(message, vim.log.levels.WARN, { title = "Orgsidian" })
end

function M.setup(opts)
    opts = opts or {}

    if configured and vim.deep_equal(configured, opts) then
        return
    end

    require("orgsidian.ui.options").validate(opts)
    configured = vim.deepcopy(opts)

    require("orgsidian.ui.annotations").setup(opts.annotations)
    require("orgsidian.ui.buffers").setup({
        -- Virtual lines sharing the EOF anchor follow creation order, not
        -- highlight priority. Keep the footer after contextual blocks/lines.
        require("orgsidian.ui.annotations"),
        require("orgsidian.ui.footer"),
    })
    vim.api.nvim_create_user_command("Orgsidian", function(args)
        if args.fargs[1] == "reload" and #args.fargs == 1 then
            require("orgsidian.workspace.controller").reload()

            return
        end

        if args.fargs[1] == "refresh" and #args.fargs == 1 then
            require("orgsidian.ui.buffers").refresh()

            return
        end

        if args.fargs[1] == "annotations" and #args.fargs == 2 then
            if not require("orgsidian.ui.annotations").configure(args.fargs[2]) then
                warn("Usage: :Orgsidian annotations [line|block|after|below|off]")
            end

            return
        end

        if
            args.fargs[1] ~= "panel"
            or #args.fargs > 2
            or (args.fargs[2] and not vim.tbl_contains({ "float", "split" }, args.fargs[2]))
        then
            warn("Usage: :Orgsidian panel [float|split] | refresh | reload | annotations [line|block|after|below|off]")

            return
        end

        require("orgsidian.ui.panel").open(args.fargs[2])
    end, {
        nargs = "+",
        desc = "Org: Show or refresh relationships (Orgsidian)",
        complete = function(lead, line)
            local choices = line:match("^%s*Orgsidian%s+panel%s+") and { "float", "split" }
                or line:match("^%s*Orgsidian%s+annotations%s+") and { "line", "block", "after", "below", "off" }
                or { "panel", "refresh", "reload", "annotations" }

            return vim.tbl_filter(function(value)
                return vim.startswith(value, lead)
            end, choices)
        end,
    })
end

return M
