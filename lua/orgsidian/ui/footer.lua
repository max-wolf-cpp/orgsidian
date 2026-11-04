local M = {}
local namespace = vim.api.nvim_create_namespace("orgsidian.footer")
local standard_states = { "TODO", "DOING", "BLOCKED", "DONE", "CANCELLED" }

function M.render(buf, graph, err)
    local summary, failure

    if graph then
        summary, failure = require("orgsidian.context").summary(graph, vim.api.nvim_buf_get_name(buf))
    end
    err = err or failure
    local separator = Obsidian and Obsidian.opts and Obsidian.opts.footer.separator

    if type(separator) ~= "string" then
        separator = string.rep("-", 80)
    end

    local lines = { { { separator, "Comment" } } }
    local title = { { "Orgsidian", "Title" } }

    if summary then
        title[#title + 1] = {
            (" · %d %s · %d %s"):format(
                summary.tasks,
                summary.tasks == 1 and "task" or "tasks",
                summary.documents,
                summary.documents == 1 and "document" or "documents"
            ),
            "Comment",
        }
        title[#title + 1] = {
            (" · %d unresolved"):format(summary.issues),
            summary.issues > 0 and "DiagnosticWarn" or "Comment",
        }

        if summary.warnings > 0 then
            title[#title + 1] = { (" · %d index warnings"):format(summary.warnings), "DiagnosticWarn" }
        end
        lines[#lines + 1] = title
        local states, order = {}, vim.deepcopy(standard_states)
        local custom = {}

        for name in pairs(summary.states) do
            if not vim.tbl_contains(order, name) then
                custom[#custom + 1] = name
            end
        end

        table.sort(custom)
        vim.list_extend(order, custom)

        for _, name in ipairs(order) do
            if summary.states[name] then
                if #states > 0 then
                    states[#states + 1] = { " · ", "Comment" }
                end

                local group = name == "TODO" and "@org.keyword.todo"
                    or name == "DONE" and "@org.keyword.done"
                    or "@org.keyword.face." .. name
                states[#states + 1] = { name .. " " .. summary.states[name], group }
            end
        end

        if #states > 0 then
            lines[#lines + 1] = states
        end
    else
        title[#title + 1] =
            { " · " .. (err or "Indexing vault…"):gsub("[\r\n]+", " "), err and "DiagnosticWarn" or "Comment" }
        lines[#lines + 1] = title
    end

    vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    -- A distinct EOF anchor keeps our rows after the native footer even when
    -- Obsidian's asynchronous backlink response renders its footer later.
    vim.api.nvim_buf_set_extmark(buf, namespace, vim.api.nvim_buf_line_count(buf), 0, {
        virt_lines = lines,
        virt_lines_above = true,
        priority = 200,
    })
    vim.b[buf].orgsidian_summary = summary
    vim.b[buf].orgsidian_footer_ready = summary ~= nil or err ~= nil
end

function M.clear(buf)
    vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    vim.b[buf].orgsidian_summary, vim.b[buf].orgsidian_footer_ready = nil, nil
end

return M
