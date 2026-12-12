-- Run from the repository root: nvim --headless -u NONE -i NONE -l tests/config.lua
vim.opt.rtp:prepend(assert(vim.uv.cwd()))

local calls = {}
local notifications = {}
local failures = {}
local mutate_options = false

vim.notify = function(message, level, opts)
    notifications[#notifications + 1] = { message = message, level = level, title = opts.title }
end

-- Native setup stubs record arguments and can emulate mutation or errors.
local function provide(name)
    package.preload[name] = function()
        return {
            setup = function(opts)
                calls[#calls + 1] = { name = name, options = opts }

                if failures[name] then
                    error(failures[name], 0)
                end

                if mutate_options then
                    opts.native_mutation = true
                    if opts.templates then
                        opts.templates.folder = "Changed by native setup"
                    end
                end
            end,
        }
    end
end

local function reset()
    calls = {}
    notifications = {}
    failures = {}
    mutate_options = false
end

provide("orgmode")
provide("obsidian")

local plugin = require("orgsidian")
local config = require("orgsidian.config")

-- No sections means availability checks only, with no native setup calls.
assert(plugin.setup() == true)
assert(#calls == 0 and #notifications == 0)

-- Both namespaces retain native nested values, lists, callbacks and false flags.
local naming = function(title)
    return title
end
local options = {
    obsidian = {
        notes_subdir = "Notes",
        workspaces = { { name = "Work", path = "vault" } },
        templates = { folder = "Templates", date_format = "DD-MM-YYYY" },
        note_id_func = naming,
        frontmatter = { enabled = false },
    },
    orgmode = {
        org_agenda_files = { "tasks.org", "projects.org" },
        org_todo_keywords = { "TODO", "DOING", "|", "DONE" },
        org_hide_emphasis_markers = false,
    },
}

assert(plugin.setup(options) == true)
assert(#calls == 2 and calls[1].name == "orgmode" and calls[2].name == "obsidian")
assert(vim.deep_equal(calls[1].options, options.orgmode))
assert(vim.deep_equal(calls[2].options, options.obsidian))
assert(calls[2].options.note_id_func == naming)

-- Native mutation cannot alter the caller's table or our stored configuration.
reset()
mutate_options = true

assert(plugin.setup(options) == true)
assert(calls[2].options.templates.folder == "Changed by native setup")
assert(options.obsidian.templates.folder == "Templates")
assert(config.options.obsidian.templates.folder == "Templates")
assert(options.orgmode.native_mutation == nil and config.options.orgmode.native_mutation == nil)

-- Even shared tables in the two namespaces produce independent native copies.
reset()
mutate_options = true
local shared = { templates = { folder = "Shared" }, workspaces = {} }

assert(plugin.setup({ orgmode = shared, obsidian = shared }) == true)
assert(calls[1].options ~= calls[2].options)
assert(calls[1].options.templates ~= calls[2].options.templates)
assert(shared.templates.folder == "Shared")
assert(config.options.orgmode.templates.folder == "Shared")

-- An omitted section is skipped; an explicit empty table invokes native defaults.
reset()

assert(plugin.setup({ orgmode = {} }) == true)
assert(#calls == 1 and calls[1].name == "orgmode" and next(calls[1].options) == nil)

reset()

assert(plugin.setup({ obsidian = {} }) == true)
assert(#calls == 0, "An empty Obsidian section defers setup until entering a vault")

-- Validate both sections before any native setup or configuration replacement.
reset()
local previous = config.options

for _, invalid in ipairs({ false, "invalid", 42 }) do
    assert(not pcall(plugin.setup, { orgmode = {}, obsidian = invalid }))
    assert(not pcall(plugin.setup, { orgmode = invalid, obsidian = {} }))
    assert(not pcall(plugin.setup, { orgmode = {}, navigation = invalid }))
    assert(not pcall(plugin.setup, { orgmode = {}, navigation = { org_files = invalid } }))
    assert(not pcall(plugin.setup, { orgmode = {}, navigation = { prepare_markdown = invalid } }))
    assert(not pcall(plugin.setup, { orgmode = {}, formatter = invalid }))
    assert(not pcall(plugin.setup, { orgmode = {}, sync = invalid }))
    if invalid ~= false then
        assert(not pcall(plugin.setup, { orgmode = {}, formatter = { format_on_save = invalid } }))
    end
    assert(config.options == previous and #calls == 0)
end

-- Invalid UI settings fail before either native setup or stored configuration.
for _, invalid in ipairs({
    false,
    { annotations = false },
    { annotations = { mode = "unknown" } },
    { annotations = { position = "above" } },
    { annotations = { max_items = 0 } },
    { annotations = { gap = -1 } },
    { annotations = { block_width = math.huge } },
    { panel = { mode = false } },
    { panel = { mode = "tab" } },
    { panel = { border = 42 } },
    { prepare = true },
    { org_backend = {} },
}) do
    assert(not pcall(plugin.setup, { orgmode = {}, obsidian = {}, ui = invalid }))
    assert(config.options == previous and #calls == 0)
end

-- Visual settings are validated before any native plugin is configured.
for _, invalid in ipairs({
    false,
    { highlights = "blue" },
    { highlights = { Example = false } },
    { agenda = true },
    { agenda = { now = "" } },
    { checkboxes = true },
    { checkboxes = { concealcursor = "yes" } },
    { checkboxes = { symbols = { todo = { "x" } } } },
    { checkboxes = { symbols = { unknown = { "x", "Normal" } } } },
    { org = { conceallevel = 4 } },
    { org = { conceallevel = 1.5 } },
    { org = { concealcursor = "z" } },
}) do
    assert(not pcall(plugin.setup, { orgmode = {}, visual = invalid }))
    assert(config.options == previous and #calls == 0)
end

-- A native exception produces one useful error and stops subsequent setup calls.
reset()
failures.orgmode = "invalid org option"

assert(plugin.setup({ orgmode = {}, obsidian = { workspaces = {} } }) == false)
assert(#calls == 1 and calls[1].name == "orgmode")
assert(#notifications == 1 and notifications[1].title == "Orgsidian")
assert(notifications[1].level == vim.log.levels.ERROR)
assert(notifications[1].message:find("orgmode", 1, true))
assert(notifications[1].message:find("invalid org option", 1, true))

-- If a later plugin fails, earlier native changes are not rolled back.
reset()
failures.obsidian = "workspace is missing"

assert(plugin.setup({ orgmode = {}, obsidian = { workspaces = {} } }) == false)
assert(#calls == 2 and #notifications == 1)
assert(notifications[1].message:find("obsidian", 1, true))
assert(notifications[1].message:find("workspace is missing", 1, true))

print("PASS: native options, callbacks, copy isolation, omitted/empty sections, validation and setup failures")
