local M = {}

local namespace = vim.api.nvim_create_namespace("OrgCheckboxes")

function M.setup(opts)
    if not opts or not opts.symbols then
        vim.api.nvim_set_decoration_provider(namespace, {})

        return
    end

    local query = vim.treesitter.query.parse("org", "(checkbox) @checkbox")
    local roots = {}

    vim.api.nvim_set_decoration_provider(namespace, {
        on_start = function()
            roots = {}
        end,
        on_win = function(_, _, buf)
            if vim.bo[buf].filetype ~= "org" then
                return false
            end

            local parser = vim.treesitter.get_parser(buf, "org")
            local tree = parser:parse()[1]

            if not tree then
                return false
            end

            roots[buf] = tree:root()
        end,
        on_line = function(_, win, buf, row)
            local conceal = opts.concealcursor or row ~= vim.api.nvim_win_get_cursor(win)[1] - 1

            for _, node in query:iter_captures(roots[buf], buf, row, row + 1) do
                local start_row, start_col, end_row, end_col = node:range()

                if start_row == row then
                    local text = vim.treesitter.get_node_text(node, buf)
                    local state = text:match("[Xx]") and "done" or text:match("%-") and "half" or "todo"
                    local symbol = opts.symbols[state]

                    if not symbol then
                        return
                    end

                    vim.api.nvim_buf_set_extmark(buf, namespace, row, start_col, {
                        end_row = end_row,
                        end_col = end_col,
                        hl_group = symbol[2],
                        virt_text = conceal and { { "[" .. symbol[1] .. "]", symbol[2] } } or nil,
                        virt_text_pos = "overlay",
                        hl_mode = "combine",
                        priority = 200,
                        ephemeral = true,
                    })
                end
            end
        end,
    })
end

return M
