local M = {}
local paths = require("orgsidian.paths")
local vaults = require("orgsidian.vault")
local managed = false
local initializing = false
local rejected = {}
local pending_write

function M.manages(opts)
    return opts ~= nil and opts.workspaces == nil and opts.dir == nil
end

local function is_note(buf)
    local filetype = vim.bo[buf].filetype

    return vim.bo[buf].buftype == "" and (filetype == "markdown" or filetype == "quarto")
end

local function detach(buf, root)
    for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf, name = "obsidian-ls" })) do
        if not root or paths.canonical(client.config.root_dir) ~= paths.canonical(root) then
            vim.lsp.buf_detach_client(buf, client.id)

            if vim.tbl_isempty(client.attached_buffers) then
                client:stop()
            end
        end
    end

    if not root then
        vim.b[buf].obsidian_buffer = nil
    end
end

local function registered(root)
    for index, workspace in ipairs(Obsidian.workspaces or {}) do
        if paths.canonical(tostring(workspace.root)) == paths.canonical(root) then
            return workspace, index
        end
    end
end

local function prune()
    for i = #Obsidian.workspaces, 1, -1 do
        local workspace = Obsidian.workspaces[i]

        if workspace.name ~= ".obsidian.wiki" and not vaults.is_root(tostring(workspace.root)) then
            table.remove(Obsidian.workspaces, i)
        end
    end
end

local function spec(workspace, overrides)
    return { name = workspace.name, path = workspace.root, strict = true, overrides = vim.deepcopy(overrides) }
end

local function error_message(err)
    local message = tostring(err)
    message = message:match("^(.-)\nstack traceback:") or message

    return (message:gsub("^[^\n]-:%d+: ", ""))
end

local function warn_invalid(workspace, overrides, err)
    rejected[workspace.root] = overrides
    vim.notify(
        ("Invalid Obsidian settings in %s:\n%s"):format(workspace.config_path, error_message(err)),
        vim.log.levels.ERROR,
        { title = "Orgsidian" }
    )
end

local function initialize(workspace, overrides)
    local opts = vim.deepcopy(require("orgsidian.config").options.obsidian)
    opts.workspaces = { spec(workspace, overrides) }

    local previous = Obsidian
    initializing = true
    local ok, err = pcall(require("obsidian").setup, opts)
    initializing = false

    if not ok or not (Obsidian and Obsidian.opts) then
        local failure = (not ok and err) or (Obsidian and Obsidian._config_error)
        Obsidian = previous

        return false, failure or "Obsidian setup failed"
    end

    -- Native selection by prefix alone can route an unregistered nested vault
    -- through its parent. Use discovery for managed vaults and keep native help.
    local api = require("obsidian.api")
    local find = api.find_workspace

    api.find_workspace = function(path)
        if managed then
            local root = vaults.find_root_for_path(tostring(path))

            if root then
                return registered(root)
            end

            local native = find(path)

            if native and native.name == ".obsidian.wiki" then
                return native
            end

            return nil
        end

        return find(path)
    end

    require("orgsidian.navigation").attach_obsidian()

    return true
end

local function select_workspace(workspace)
    if workspace == Obsidian.workspace then
        return true
    end

    local previous, dir, opts = Obsidian.workspace, Obsidian.dir, Obsidian.opts
    local ok, err = pcall(require("obsidian.workspace").set, workspace)

    -- Native setup publishes these fields before creating vault directories.
    if not ok then
        Obsidian.workspace, Obsidian.dir, Obsidian.opts = previous, dir, opts
    end

    return ok, err
end

local function register(workspace, overrides, index)
    if not (Obsidian and Obsidian.opts) then
        return initialize(workspace, overrides)
    end

    local created, candidate = pcall(require("obsidian.workspace").new, spec(workspace, overrides))
    if not created or not candidate then
        return false, candidate or ("Cannot open vault directory: " .. workspace.root)
    end

    -- Keep the candidate visible to native callbacks during activation.
    local workspaces = Obsidian.workspaces
    local slot = index or (#workspaces + 1)
    local previous = workspaces[slot]
    workspaces[slot] = candidate

    local applied, err = select_workspace(candidate)
    if not applied then
        workspaces[slot] = previous
    end

    return applied, err
end

local function select_registered(workspace)
    local ok, err = select_workspace(workspace)

    if not ok then
        vim.notify_once(
            ("Cannot switch Obsidian vault %s:\n%s"):format(tostring(workspace.root), error_message(err)),
            vim.log.levels.ERROR,
            { title = "Orgsidian" }
        )
    end

    return ok
end

function M.ensure(buf, workspace, retry)
    if not managed or initializing then
        return false
    end

    local root = workspace and workspace.root

    if Obsidian and Obsidian.workspaces then
        prune()
    end

    if is_note(buf) then
        local native = Obsidian
            and Obsidian.opts
            and require("obsidian.api").find_workspace(vim.api.nvim_buf_get_name(buf))

        if not native or native.name ~= ".obsidian.wiki" then
            detach(buf, root)
        end
    end

    if not root or workspace.status == "loading" then
        return false
    end

    local selected, index

    if Obsidian and Obsidian.opts then
        selected, index = registered(root)
    end

    local local_options = workspace.overrides.obsidian or {}
    if selected and selected.name == workspace.name and vim.deep_equal(selected.overrides, local_options) then
        rejected[root] = nil
    elseif retry or not vim.deep_equal(rejected[root], local_options) then
        local applied, err = register(workspace, local_options, index)

        if applied then
            rejected[root] = nil

            return true
        end

        if not selected and not vim.tbl_isempty(local_options) then
            local fallback, fallback_error = register(workspace, {})
            if not fallback then
                err = error_message(err) .. "\nGlobal settings also failed: " .. error_message(fallback_error)
            end

            warn_invalid(workspace, local_options, err)

            return fallback
        end

        warn_invalid(workspace, local_options, err)
    end

    return selected ~= nil and select_registered(selected)
end

function M.enter(buf, workspace, event)
    if not managed or (event ~= "reload" and not is_note(buf)) then
        return
    end

    pending_write = nil
    local initialized = Obsidian and Obsidian.opts

    if not M.ensure(buf, workspace, event == "reload") or not is_note(buf) or (event == "FileType" and initialized) then
        return
    end

    -- The native handler only attaches to buffers whose FileType it observed.
    local filter = { group = "obsidian_setup", buffer = buf }

    if #vim.api.nvim_get_autocmds(vim.tbl_extend("force", filter, { event = "BufEnter" })) == 0 then
        filter.modeline = false
        vim.api.nvim_exec_autocmds("FileType", filter)
        vim.api.nvim_exec_autocmds("BufEnter", filter)
    end
end

local function finish_write(write)
    if pending_write ~= write then
        return
    end

    pending_write = nil

    if Obsidian.workspace == write.selected and Obsidian.workspace ~= write.previous then
        local root = tostring(write.previous.root)
        local previous = vaults.is_root(root) and registered(root)

        if previous then
            select_registered(previous)
        end
    end
end

function M.setup(enabled)
    managed = enabled
    pending_write = nil
    rejected = {}
    local group = vim.api.nvim_create_augroup("OrgsidianObsidian", { clear = true })

    if not managed then
        return
    end

    vim.api.nvim_create_user_command("Obsidian", function(args)
        local buf = vim.api.nvim_get_current_buf()

        if not M.ensure(buf, require("orgsidian.workspace").for_buffer(buf)) then
            vim.notify(
                "Obsidian is available only inside a detected vault.",
                vim.log.levels.WARN,
                { title = "Orgsidian" }
            )

            return
        end

        local commands = require("obsidian.commands")

        if #args.fargs == 0 then
            commands.show_menu(args)
        else
            commands.handle_command(args)
        end
    end, {
        nargs = "*",
        range = true,
        complete = function(...)
            if vaults.find_root() and Obsidian and Obsidian.opts then
                return require("obsidian.commands").get_completions(...)
            end

            return {}
        end,
    })

    vim.api.nvim_create_autocmd("BufWritePre", {
        group = group,
        callback = function(event)
            if not is_note(event.buf) or not (Obsidian and Obsidian.workspace) then
                return
            end

            local previous = Obsidian.workspace
            local workspace = require("orgsidian.workspace").for_buffer(event.buf)
            M.ensure(event.buf, workspace)

            if pending_write then
                pending_write.selected = Obsidian.workspace
            elseif Obsidian.workspace ~= previous then
                local write = { previous = previous, selected = Obsidian.workspace }
                pending_write = write

                -- Also restore after a failed write, which has no BufWritePost.
                vim.schedule(function()
                    finish_write(write)
                end)
            end
        end,
    })
end

return M
