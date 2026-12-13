local M = {}
local paths = require("orgsidian.paths")
local merge = require("orgsidian.workspace.merge")
local contexts = {}
local baseline
local active
local opening = false
local wrapped_window
local wrapped_action

local components = { "files", "links", "agenda", "capture", "completion", "org_mappings" }

local function relative(root, path)
    if path == "" or path:match("^[/\\]") or path:match("^%a:[/\\]") or path:match("^~[/\\]") then
        return path
    end

    return vim.fs.joinpath(root, path)
end

function M.options(workspace)
    if not baseline then
        return nil
    end

    if not workspace then
        return vim.deepcopy(baseline)
    end

    local root = workspace.root
    local overrides = workspace.overrides.orgmode or {}
    local opts = merge.options(baseline, overrides)
    local agenda = opts.org_agenda_files

    if type(agenda) == "string" then
        agenda = agenda == "" and {} or { agenda }
    end

    if overrides.org_agenda_files == nil and (not agenda or vim.tbl_isempty(agenda)) then
        agenda = { "**/*.org" }
    end

    opts.org_agenda_files = vim.tbl_map(function(path)
        return relative(root, path)
    end, agenda)

    local inbox = opts.org_default_notes_file

    if not inbox or (inbox == "" and overrides.org_default_notes_file == nil) then
        inbox = "inbox.org"
    end

    opts.org_default_notes_file = relative(root, inbox)

    for _, template in pairs(opts.org_capture_templates or {}) do
        if type(template) == "table" then
            template.target = template.target and relative(root, template.target) or opts.org_default_notes_file
        end
    end

    return opts
end

local function build(org, opts, root)
    local files = require("orgmode.files"):new({ paths = opts.org_agenda_files })

    if root then
        local discover = files._discover_files

        files._discover_files = function(self)
            return discover(self):next(function(filenames)
                self._path_cache = vim.tbl_filter(function(filename)
                    return paths.in_vault(filename, root)
                end, filenames)

                return self._path_cache
            end)
        end
    end

    local links = require("orgmode.org.links"):new({ files = files })
    require("orgsidian.navigation").attach_org(links)

    local agenda = require("orgmode.agenda"):new({ files = files, links = links, highlighter = org.highlighter })
    -- Capture compiles templates eagerly, before this context becomes active.
    local templates = require("orgmode.capture.templates"):new(opts.org_capture_templates)
    local capture = require("orgmode.capture"):new({ files = files, templates = templates })
    local completion = require("orgmode.org.autocompletion"):new({ files = files, links = links })

    return {
        root = root,
        opts = opts,
        files = files,
        links = links,
        agenda = agenda,
        capture = capture,
        completion = completion,
        org_mappings = require("orgmode.org.mappings"):new({
            files = files,
            links = links,
            agenda = agenda,
            capture = capture,
            completion = completion,
        }),
    }
end

function M.ensure()
    local context = M.sync()

    if context and context.root then
        return true
    end

    vim.notify("Org agenda, capture and search require a detected vault.", vim.log.levels.WARN, {
        title = "Orgsidian",
    })

    return false
end

local function restrict_commands()
    local options = require("orgsidian.config").options.vault or {}

    if not options.require_for_org then
        return
    end

    local function guard(action)
        return function(...)
            if M.ensure() then
                return action(...)
            end
        end
    end

    -- selene: allow(global_usage)
    local commands = _G.Org

    for _, name in ipairs({ "agenda", "capture" }) do
        local command = commands[name]

        for key, action in pairs(command) do
            command[key] = guard(action)
        end

        local meta = getmetatable(command)
        meta.__call = guard(meta.__call)
    end
end

local function select_context(context)
    if not context or active == context then
        return
    end

    local org = require("orgmode").instance()
    local config = require("orgmode.config")
    config.opts = vim.deepcopy(context.opts)
    config.todo_keywords, config.priorities = nil, nil

    for _, component in ipairs(components) do
        org[component] = context[component]
    end

    -- A single clock instance keeps a running interval across vault switches.
    org.clock.files = context.files
    active = context
    require("orgmode.org.global")(org)
    restrict_commands()
end

local function bind_agenda(context, key)
    local render = context.agenda.render

    context.agenda.render = function(self, ...)
        select_context(context)
        opening = true
        local ok, result = pcall(render, self, ...)
        opening = false

        if not ok then
            error(result, 0)
        end

        local win = self:_get_window()

        if win then
            vim.b[vim.api.nvim_win_get_buf(win)].orgmode_workspace = key
        end

        return result
    end
end

function M.activate(workspace)
    if not baseline or (workspace and workspace.status == "loading") then
        return active
    end

    local root = workspace and workspace.root

    -- Preserve the initial native instance until a vault actually needs it.
    if not root and not active then
        return nil
    end

    local key = root and paths.canonical(root) or ""
    local opts = M.options(workspace)
    local context = contexts[key]

    if not context or not vim.deep_equal(context.opts, opts) then
        context = build(require("orgmode").instance(), opts, root)
        contexts[key] = context
        bind_agenda(context, key)

        if root then
            require("orgsidian.index").refresh_if_scanned(root)
        end
    end

    select_context(context)
    context.files:load()

    return context
end

function M.sync(buf)
    if not baseline or opening then
        return active
    end

    buf = buf or vim.api.nvim_get_current_buf()
    local owner = vim.b[buf].orgmode_workspace

    if owner ~= nil then
        select_context(contexts[owner])

        return active
    end

    if vim.bo[buf].buftype ~= "" then
        return active
    end

    return M.activate(require("orgsidian.workspace").for_buffer(buf))
end

function M.backend(buf)
    local previous = active
    local context = M.activate(require("orgsidian.workspace").for_buffer(buf))

    if context then
        return context,
            function()
                if previous then
                    select_context(previous)
                else
                    M.activate(nil)
                end
            end
    end

    return require("orgmode").instance()
end

function M.setup()
    local orgmode = require("orgmode")

    if not orgmode.instance then
        return
    end

    baseline = vim.deepcopy(require("orgmode.config").opts)
    contexts, active = {}, nil
    restrict_commands()

    if orgmode.action ~= wrapped_action then
        local action = orgmode.action

        wrapped_action = function(name, ...)
            local options = require("orgsidian.config").options.vault or {}

            if options.require_for_org and (name == "agenda.prompt" or name == "capture.prompt") and not M.ensure() then
                return
            end

            return action(name, ...)
        end

        orgmode.action = wrapped_action
    end

    local utils = require("orgmode.utils")

    if utils.open_tmp_org_window == wrapped_window then
        return
    end

    local open = utils.open_tmp_org_window

    wrapped_window = function(...)
        local owner = active and active.root
        opening = true
        local ok, result = pcall(open, ...)
        opening = false

        if not ok then
            error(result, 0)
        end

        vim.b.orgmode_workspace = owner and paths.canonical(owner) or ""

        return result
    end

    utils.open_tmp_org_window = wrapped_window
end

function M.restore_baseline()
    if baseline then
        require("orgmode.config").opts = vim.deepcopy(baseline)
    end
end

return M
