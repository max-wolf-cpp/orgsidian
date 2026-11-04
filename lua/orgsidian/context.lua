local M = {}
local documents = require("orgsidian.document")
local paths = require("orgsidian.paths")

local function compare(a, b)
    if a.object.done ~= b.object.done then
        return not a.object.done
    end

    local priority_a, priority_b = a.object.priority or "Z", b.object.priority or "Z"

    if priority_a ~= priority_b then
        return priority_a < priority_b
    end

    if a.object.path ~= b.object.path then
        return a.object.path < b.object.path
    end

    return a.object.row < b.object.row
end

function M.query(graph, path, row)
    local doc = graph.documents[paths.canonical(path)]

    if not doc then
        return nil, "Source document was not indexed."
    end

    local subject = doc.format == "org" and row ~= nil and documents.owner(doc, row) or doc.file
    local context = { subject = subject, doc = doc, tasks = {}, documents = {}, objects = {}, issues = {}, states = {} }
    local related, document_groups = {}, {}
    local function belongs(object)
        return subject.kind == "file" and paths.canonical(object.path) == paths.canonical(path)
            or object.key == subject.key
    end

    for _, edge in ipairs(graph.edges) do
        local source, target = graph.objects[edge.source], graph.objects[edge.target]
        local other, here, direction

        if belongs(source) then
            other, here, direction = target, source, "outgoing"
        elseif belongs(target) then
            other, here, direction = source, target, "incoming"
        end

        if other and not belongs(other) then
            local entry = related[other.key]

            if not entry then
                entry = { object = other, relations = {} }
                related[other.key] = entry

                if other.state then
                    context.tasks[#context.tasks + 1] = entry
                    context.states[other.state] = (context.states[other.state] or 0) + 1
                elseif other.path:lower():match("%.org$") and other.kind ~= "file" then
                    context.objects[#context.objects + 1] = entry
                else
                    local group_key = paths.canonical(other.path)
                    local group = document_groups[group_key]

                    if not group then
                        group = { object = graph.documents[group_key].file, entries = {} }
                        document_groups[group_key] = group
                        context.documents[#context.documents + 1] = group
                    end
                    group.entries[#group.entries + 1] = entry
                end
            end
            entry.relations[#entry.relations + 1] = {
                scope = here,
                heading = here.kind == "block" and graph.objects[here.parent] or here,
                direction = direction,
                edge = edge,
            }
        end
    end

    for _, issue in ipairs(graph.issues) do
        local include = belongs(graph.objects[issue.source])

        if subject.kind == "file" then
            for _, filename in ipairs(issue.filenames) do
                include = include or paths.canonical(filename) == paths.canonical(path)
            end
        end

        if include then
            context.issues[#context.issues + 1] = issue
        end
    end

    table.sort(context.tasks, compare)
    table.sort(context.objects, compare)
    table.sort(context.documents, function(a, b)
        return a.object.path < b.object.path
    end)

    return context
end

---Keep file, heading and block relationships distinct for contextual views.
---A block is displayed at its containing heading; repeated links collapse per
---scope, without copying a file link into every heading or child task.
function M.scopes(graph, path)
    local doc = graph.documents[paths.canonical(path)]

    if not doc then
        return {}
    end

    local groups, ordered = {}, {}
    local function add(here, other)
        if here.key == other.key then
            return
        end

        if paths.canonical(here.path) == paths.canonical(other.path) and doc.format ~= "org" then
            return
        end

        local scope = here.kind == "block" and graph.objects[here.parent] or here
        local group = groups[scope.key]

        if not group then
            group = { scope = scope, tasks = {}, documents = {}, objects = {}, seen = {} }
            groups[scope.key] = group
            ordered[#ordered + 1] = group
        end

        if group.seen[other.key] then
            return
        end
        group.seen[other.key] = true
        local destination = other.state and group.tasks
            or other.path:lower():match("%.org$") and other.kind ~= "file" and group.objects
            or group.documents
        destination[#destination + 1] = { object = other }
    end

    local key = paths.canonical(path)

    for _, edge in ipairs(graph.edges) do
        local source, target = graph.objects[edge.source], graph.objects[edge.target]

        if paths.canonical(source.path) == key then
            add(source, target)
        end

        if paths.canonical(target.path) == key then
            add(target, source)
        end
    end

    for _, group in ipairs(ordered) do
        table.sort(group.tasks, compare)
        local function by_location(a, b)
            return a.object.path == b.object.path and a.object.row < b.object.row or a.object.path < b.object.path
        end

        table.sort(group.documents, by_location)
        table.sort(group.objects, by_location)
        group.seen = nil
    end

    table.sort(ordered, function(a, b)
        if (a.scope.kind == "file") ~= (b.scope.kind == "file") then
            return a.scope.kind == "file"
        end

        return a.scope.row < b.scope.row
    end)

    return ordered
end

---Whole-file totals: own Org tasks plus directly related external tasks;
---connected files include both formats and are counted once per path.
function M.summary(graph, path)
    local context, err = M.query(graph, path)

    if not context then
        return nil, err
    end

    local result = { tasks = 0, states = {}, documents = 0, issues = #context.issues, warnings = #graph.errors }
    local seen = {}
    local function count(object)
        if object.state and not seen[object.key] then
            seen[object.key] = true
            result.tasks = result.tasks + 1
            result.states[object.state] = (result.states[object.state] or 0) + 1
        end
    end

    for _, object in ipairs(context.doc.headings) do
        count(object)
    end

    for _, entry in ipairs(context.tasks) do
        count(entry.object)
    end

    local connected, key = {}, paths.canonical(path)

    for _, edge in ipairs(graph.edges) do
        local source, target = graph.objects[edge.source], graph.objects[edge.target]
        local a, b = paths.canonical(source.path), paths.canonical(target.path)

        if a == key and b ~= key then
            connected[b] = true
        elseif b == key and a ~= key then
            connected[a] = true
        end
    end
    result.documents = vim.tbl_count(connected)

    return result
end

return M
