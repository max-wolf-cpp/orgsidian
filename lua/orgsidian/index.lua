local M = {}
local paths = require("orgsidian.paths")
local documents = require("orgsidian.document")
local vaults = require("orgsidian.vault")
local caches = {}

local function cache_for(root)
    local key = paths.canonical(root)
    caches[key] = caches[key] or { files = {}, generation = 0, callbacks = {}, listeners = {}, pending = {} }

    return caches[key]
end

function M.get(root)
    return cache_for(root).graph
end

---Share completed snapshots between views, without cancelling their requests.
function M.subscribe(root, listener)
    local cache = cache_for(root)
    cache.listeners[listener] = true

    return function()
        cache.listeners[listener] = nil
    end
end

---Debounce automatic requests across buffers in the same vault.
function M.request(root, callback)
    local cache = cache_for(root)

    if callback then
        cache.pending[#cache.pending + 1] = callback
    end

    cache.scheduled = (cache.scheduled or 0) + 1
    local request = cache.scheduled
    vim.defer_fn(function()
        if cache.scheduled == request then
            M.scan(root)
        end
    end, 250)
end

local function supported(path)
    return path:lower():match("%.md$") or path:lower():match("%.qmd$") or path:lower():match("%.org$")
end

local function snapshot(path)
    local buf = paths.loaded_buffer(path)

    if buf and vim.bo[buf].modified then
        return "buffer:" .. buf .. ":" .. vim.api.nvim_buf_get_changedtick(buf),
            function()
                return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
            end
    end

    local stat = assert(vim.uv.fs_stat(path), "File disappeared: " .. path)
    local stamp = table.concat({ "disk", stat.mtime.sec, stat.mtime.nsec, stat.size }, ":")

    return stamp, function()
        return vim.fn.readfile(path)
    end
end

local function org_options(root)
    local workspace = require("orgsidian.workspace").load(root)
    local options = require("orgsidian.workspace.org").options(workspace)

    return options or vim.deepcopy(require("orgmode.config").opts)
end

---Enumerate on demand, reuse unchanged document snapshots, and yield between
---batches. Cursor movement reuses the panel's graph; document edits trigger scans.
function M.scan(root, callback)
    local cache = cache_for(root)
    cache.scheduled = (cache.scheduled or 0) + 1
    vim.list_extend(cache.callbacks, cache.pending)
    cache.pending = {}

    if callback then
        cache.callbacks[#cache.callbacks + 1] = callback
    end

    cache.generation = cache.generation + 1
    local generation = cache.generation
    local function cancelled()
        return cache.generation ~= generation
    end

    local function publish(graph, message)
        if cancelled() then
            return
        end

        local callbacks = cache.callbacks
        cache.callbacks = {}

        for listener in pairs(cache.listeners) do
            callbacks[#callbacks + 1] = listener
        end

        for _, notify in ipairs(callbacks) do
            notify(graph, message)
        end
    end

    local function fail(message)
        if not cancelled() then
            publish(nil, message)
        end
    end

    local resolved, options = pcall(org_options, root)
    if not resolved then
        fail("Cannot resolve Org settings: " .. tostring(options))

        return
    end

    if cancelled() then
        return
    end

    local same_org_options = vim.deep_equal(cache.org_options, options)

    local ok, err = pcall(vim.system, {
        "rg",
        "--files",
        "--hidden",
        "--no-ignore",
        "-0",
        "-g",
        "*.md",
        "-g",
        "*.qmd",
        "-g",
        "*.org",
        "-g",
        "!.git/**",
        "-g",
        "!.obsidian/**",
        "-g",
        "!.rumdl_cache/**",
    }, { cwd = root }, function(result)
        vim.schedule(function()
            if cancelled() then
                return
            end

            if result.code ~= 0 and result.code ~= 1 then
                fail("Cannot scan vault: " .. vim.trim(result.stderr or "ripgrep failed"))

                return
            end

            local filenames, seen = {}, {}
            local function add(path)
                local normalized = vim.fs.normalize(path)
                local file_key = paths.canonical(normalized)
                local relative = vim.fs.relpath(root, normalized) or ""
                local excluded = false

                for component in relative:gmatch("[^/\\]+") do
                    excluded = excluded or vim.tbl_contains({ ".git", ".obsidian", ".rumdl_cache" }, component)
                end

                if
                    not seen[file_key]
                    and not excluded
                    and supported(normalized)
                    and paths.in_vault(normalized, root)
                then
                    seen[file_key] = true
                    filenames[#filenames + 1] = normalized
                end
            end

            for relative in (result.stdout or ""):gmatch("([^%z]+)%z") do
                add(vim.fs.joinpath(root, relative))
            end

            for _, buf in ipairs(vim.api.nvim_list_bufs()) do
                if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" and vim.bo[buf].modified then
                    local path = vim.api.nvim_buf_get_name(buf)

                    if path ~= "" and vaults.find_root_for_path(path) then
                        add(path)
                    end
                end
            end

            table.sort(filenames)
            local position, docs, errors, next_cache = 1, {}, {}, {}
            local function batch()
                if cancelled() then
                    return
                end

                for _ = 1, 8 do
                    local path = filenames[position]

                    if not path then
                        local built, graph = pcall(require("orgsidian.graph").build, root, docs, errors)

                        if not built then
                            fail(tostring(graph))

                            return
                        end

                        cache.files, cache.graph, cache.org_options = next_cache, graph, options
                        publish(graph)

                        return
                    end
                    position = position + 1
                    local parsed, value = pcall(function()
                        local stamp, read = snapshot(path)
                        local previous = cache.files[paths.canonical(path)]

                        if
                            previous
                            and previous.stamp == stamp
                            and (previous.document.format ~= "org" or same_org_options)
                        then
                            return previous
                        end

                        return { stamp = stamp, document = documents.parse(path, read(), options) }
                    end)

                    if parsed then
                        next_cache[paths.canonical(path)] = value
                        docs[#docs + 1] = value.document
                    else
                        errors[#errors + 1] = { path = path, message = tostring(value) }
                    end
                end

                vim.schedule(batch)
            end
            batch()
        end)
    end)

    if not ok then
        fail(tostring(err))
    end
end

---Rebuild existing views after Org settings change, including during a scan.
function M.refresh_if_scanned(root)
    local cache = caches[paths.canonical(root)]

    if cache and cache.generation > 0 then
        M.scan(root)
    end
end

return M
