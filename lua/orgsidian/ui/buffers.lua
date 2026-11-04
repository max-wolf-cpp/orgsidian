local M = {}
local paths = require("orgsidian.paths")
local vaults = require("orgsidian.vault")
local index = require("orgsidian.index")
local attached, owners, renderers = {}, {}, {}
local render

local function root_for(buf)
    if
        not vim.api.nvim_buf_is_loaded(buf)
        or vim.bo[buf].buftype ~= ""
        or not vim.tbl_contains({ "org", "markdown", "quarto" }, vim.bo[buf].filetype)
    then
        return
    end

    local path = vim.api.nvim_buf_get_name(buf)

    if
        path:match("^%a[%w+.-]*://")
        or not (path:lower():match("%.org$") or path:lower():match("%.md$") or path:lower():match("%.qmd$"))
    then
        return
    end

    local root = vaults.find_root(buf)

    if root and paths.in_vault(path, root) then
        local relative = vim.fs.relpath(root, path) or ""

        for component in relative:gmatch("[^/\\]+") do
            if vim.tbl_contains({ ".git", ".obsidian", ".rumdl_cache" }, component) then
                return
            end
        end

        return root
    end
end

local function detach(buf)
    local state = attached[buf]

    if not state then
        return
    end

    attached[buf] = nil
    local owner = owners[state.key]
    owner.buffers[buf] = nil

    if vim.tbl_isempty(owner.buffers) then
        owner.unsubscribe()
        owners[state.key] = nil
    end

    if vim.api.nvim_buf_is_valid(buf) then
        for _, renderer in ipairs(renderers) do
            renderer.clear(buf)
        end
    end
end

render = function(buf, graph, err)
    local state = attached[buf]

    if not state or not vim.api.nvim_buf_is_loaded(buf) then
        return
    end

    if paths.canonical(root_for(buf) or "") ~= state.key then
        detach(buf)

        return
    end

    for _, renderer in ipairs(renderers) do
        renderer.render(buf, graph, err)
    end
end

function M.redraw(buf)
    for buffer, state in pairs(attached) do
        if not buf or buf == buffer then
            render(buffer, index.get(owners[state.key].root))
        end
    end
end

local function attach(buf)
    local root = root_for(buf)
    local key = root and paths.canonical(root)

    if attached[buf] and attached[buf].key ~= key then
        detach(buf)
    end

    if not root then
        return
    end

    local fresh = attached[buf] == nil

    if not owners[key] then
        local owner = { buffers = {}, root = root }
        owners[key] = owner
        owner.unsubscribe = index.subscribe(root, function(graph, err)
            for buffer in pairs(owner.buffers) do
                render(buffer, graph, err)
            end
        end)
    end
    owners[key].buffers[buf] = true
    attached[buf] = { key = key }

    if vim.api.nvim_get_current_buf() == buf or not (Obsidian and Obsidian.opts) then
        require("orgsidian.ui.workspace").prepare(buf)
    end

    local graph = index.get(root)
    render(buf, graph)

    if fresh or not graph or not graph.documents[paths.canonical(vim.api.nvim_buf_get_name(buf))] then
        index.request(root)
    end
end

function M.setup(views)
    for buf in pairs(attached) do
        detach(buf)
    end
    renderers = views
    local group = vim.api.nvim_create_augroup("OrgsidianBuffers", { clear = true })
    vim.api.nvim_create_autocmd({ "FileType", "BufEnter", "BufFilePost" }, {
        group = group,
        callback = function(ev)
            vim.schedule(function()
                if vim.api.nvim_buf_is_valid(ev.buf) then
                    attach(ev.buf)
                end
            end)
        end,
    })
    vim.api.nvim_create_autocmd(
        { "TextChanged", "TextChangedI", "TextChangedP", "BufWritePost", "BufFilePost", "FileChangedShellPost" },
        {
            group = group,
            callback = function(ev)
                local root = root_for(ev.buf)

                if root and owners[paths.canonical(root)] then
                    index.request(root)
                end
            end,
        }
    )
    vim.api.nvim_create_autocmd({ "BufUnload", "BufWipeout", "BufDelete" }, {
        group = group,
        callback = function(ev)
            local root = root_for(ev.buf)
            detach(ev.buf)

            if root and owners[paths.canonical(root)] then
                index.request(root)
            end
        end,
    })
    vim.api.nvim_create_autocmd("FocusGained", {
        group = group,
        callback = function()
            for _, owner in pairs(owners) do
                index.request(owner.root)
            end
        end,
    })

    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.fn.bufwinid(buf) ~= -1 then
            attach(buf)
        end
    end
end

function M.refresh(buf)
    buf = buf or vim.api.nvim_get_current_buf()
    local root = root_for(buf)

    if not root then
        vim.notify(
            "Open an Org or Markdown document inside an Obsidian vault first.",
            vim.log.levels.WARN,
            { title = "Orgsidian" }
        )

        return
    end
    attach(buf)
    index.scan(root)
end

return M
