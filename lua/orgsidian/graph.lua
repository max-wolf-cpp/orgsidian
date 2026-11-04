local M = {}
local paths = require("orgsidian.paths")
local documents = require("orgsidian.document")
local links = require("orgsidian.link")

local function fold(value)
    return vim.fn.tolower(value)
end

local function find_files(graph, source, link)
    if link.path == "" then
        return { source.path }
    end

    local variants = { link.path }

    if not link.path:match("%.[^/]+$") and source.format == "markdown" then
        variants = { link.path .. ".md", link.path .. ".qmd" }
    end

    for _, path in ipairs(variants) do
        local matches =
            paths.resolve(vim.tbl_extend("force", link, { path = path }), source.path, graph.root, graph.filenames)
        matches = vim.tbl_filter(function(candidate)
            return graph.documents[paths.canonical(candidate)] ~= nil
        end, matches)

        if #matches > 0 then
            return matches
        end
    end

    if link.wiki and not link.path:find("/", 1, true) then
        local matches = {}

        for _, doc in pairs(graph.documents) do
            for _, alias in ipairs(doc.aliases) do
                if type(alias) == "string" and fold(alias) == fold(link.path) then
                    matches[#matches + 1] = doc.path
                    break
                end
            end
        end

        table.sort(matches)

        return matches
    end

    return {}
end

local function select_objects(doc, selector)
    if not selector or selector == "" then
        return { doc.file }
    end

    if selector:match("^%d+$") then
        local row = tonumber(selector) - 1

        return row >= 0 and row < doc.file.end_row and { documents.owner(doc, row) } or {}
    end

    local matches = {}

    if doc.format == "org" and selector:sub(1, 1) == "#" then
        for _, object in ipairs(doc.headings) do
            if object.custom_id and fold(object.custom_id) == fold(selector:sub(2)) then
                matches[#matches + 1] = object
            end
        end

        if #matches > 0 then
            return matches
        end
    end

    local wanted = documents.anchor(selector:gsub("^%*", ""))
    local block = selector:match("^#?(%^.+)$")

    for _, object in ipairs(doc.objects) do
        local heading_match = not block
            and object.kind == "heading"
            and (object.anchor == wanted or vim.endswith(object.nested_anchor, wanted))

        if heading_match or (block and object.kind == "block" and object.anchor == "#" .. block) then
            matches[#matches + 1] = object
        end
    end

    return matches
end

local function resolve(graph, source, reference)
    local link

    if reference.format == "markdown" then
        link = links.markdown(reference.raw)
    else
        link = links.parse(reference.raw)
    end

    if not link then
        return nil
    end -- URLs and unsupported protocols stay native.

    if link.id then
        return graph.ids[fold(link.id)] or {}, {}
    end

    if reference.format == "org" and link.path:sub(1, 1) == "*" then
        link.selector, link.path = link.path, ""
    end

    local extension = link.path:lower():match("%.([^./]+)$")

    if extension and not vim.tbl_contains({ "md", "qmd", "org" }, extension) then
        return nil
    end

    if source.format == "org" and link.path ~= "" and not extension then
        -- Native Org's plain links search the current file by headline title.
        link.selector, link.path = link.path, ""
    end

    local filenames = find_files(graph, source, link)
    local matches = {}

    for _, filename in ipairs(filenames) do
        vim.list_extend(matches, select_objects(graph.documents[paths.canonical(filename)], link.selector))
    end

    return matches, filenames
end

---Keep edge direction and source occurrences, expose both directions in views.
function M.build(root, docs, parse_errors)
    local graph = {
        root = root,
        documents = {},
        objects = {},
        ids = {},
        filenames = {},
        edges = {},
        issues = {},
        errors = parse_errors or {},
    }

    for _, doc in ipairs(docs) do
        graph.documents[paths.canonical(doc.path)] = doc
        graph.filenames[#graph.filenames + 1] = doc.path

        for _, object in ipairs(doc.objects) do
            graph.objects[object.key] = object

            if object.id then
                local id = fold(object.id)
                graph.ids[id] = graph.ids[id] or {}
                graph.ids[id][#graph.ids[id] + 1] = object
            end
        end
    end

    table.sort(graph.filenames)
    local edge_lookup = {}

    for _, doc in ipairs(docs) do
        for _, reference in ipairs(doc.references) do
            local matches, filenames = resolve(graph, doc, reference)

            if matches and #matches == 1 then
                local key = reference.owner .. "\0" .. matches[1].key
                local edge = edge_lookup[key]

                if not edge then
                    edge = { source = reference.owner, target = matches[1].key, occurrences = {} }
                    edge_lookup[key] = edge
                    graph.edges[#graph.edges + 1] = edge
                end
                edge.occurrences[#edge.occurrences + 1] = reference
            elseif matches then
                graph.issues[#graph.issues + 1] = {
                    source = reference.owner,
                    reference = reference,
                    reason = #matches == 0 and "missing" or "ambiguous",
                    candidates = matches,
                    filenames = filenames,
                }
            end
        end
    end

    return graph
end

return M
