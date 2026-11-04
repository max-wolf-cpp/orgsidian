local M = {}

---Virtual lines do not wrap in Neovim. Wrap display cells here, preserving
---highlights and UTF-8 characters, with a hanging indent for continuations.
local function wrap(chunks, width, indent, continuation)
    indent, continuation = math.min(indent, width - 4), math.min(continuation, width - 4)
    local result, line, used = {}, { { string.rep(" ", indent), "Comment" } }, indent
    local padding = indent
    local function flush()
        line[#line][1] = line[#line][1]:gsub("%s+$", "")
        result[#result + 1] = line
        padding, used = continuation, continuation
        line = { { string.rep(" ", padding), "Comment" } }
    end

    local function append(text, highlight)
        if line[#line][2] == highlight then
            line[#line][1] = line[#line][1] .. text
        else
            line[#line + 1] = { text, highlight }
        end
        used = used + vim.fn.strdisplaywidth(text)
    end

    for _, chunk in ipairs(chunks) do
        for token in chunk[1]:gsub("%s+", " "):gmatch("%s*%S+%s*") do
            if used > padding and used + vim.fn.strdisplaywidth(token:gsub("%s+$", "")) > width then
                flush()
            end

            if used == padding then
                token = token:gsub("^%s+", "")
            end

            for i = 0, vim.fn.strchars(token) - 1 do
                local character = vim.fn.strcharpart(token, i, 1)

                if used + vim.fn.strdisplaywidth(character) > width then
                    flush()
                end

                if character ~= " " or used > padding then
                    append(character, chunk[2])
                end
            end
        end
    end

    if used > padding then
        flush()
    end

    return result
end

function M.lines(group, root, width, gap)
    local result = {}
    local function add(chunks, indent, continuation)
        vim.list_extend(result, wrap(chunks, width, indent, continuation or indent))
    end

    local scope = group.scope.kind == "file" and "file" or "section"

    for _, category in ipairs({
        { "Related tasks", group.tasks },
        { "Related documents", group.documents },
        { "Related Org objects", group.objects },
    }) do
        if #category[2] > 0 then
            add({ { "↳ " .. category[1] .. " · " .. scope, "Comment" } }, gap)

            for _, entry in ipairs(category[2]) do
                local object = entry.object
                local path = vim.fs.relpath(root, object.path) or object.path

                if object.state then
                    local highlight = object.state == "TODO" and "@org.keyword.todo"
                        or object.state == "DONE" and "@org.keyword.done"
                        or "@org.keyword.face." .. object.state
                    add({ { object.state .. " ", highlight }, { object.title, "Normal" } }, gap + 2, gap + 4)
                    local metadata = {}

                    if object.project then
                        metadata[#metadata + 1] = object.project
                    end

                    if object.priority then
                        metadata[#metadata + 1] = "Priority " .. object.priority
                    end

                    if object.scheduled then
                        metadata[#metadata + 1] = "Scheduled: " .. object.scheduled
                    end

                    if object.deadline then
                        metadata[#metadata + 1] = "Deadline: " .. object.deadline
                    end

                    if #metadata > 0 then
                        add({ { table.concat(metadata, " · "), "Comment" } }, gap + 4)
                    end
                    add({ { path .. ":" .. (object.row + 1), "Comment" } }, gap + 4)
                else
                    local title = { { path, "Directory" } }

                    if object.kind ~= "file" then
                        title[#title + 1] = { " # " .. object.title, "Normal" }
                    end
                    add(title, gap + 2, gap + 4)
                end
            end
        end
    end

    return result
end

return M
