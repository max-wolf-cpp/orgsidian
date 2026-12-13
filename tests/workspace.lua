-- Run: nvim --headless -u NONE -i NONE -l tests/workspace.lua
local plugin_dir = assert(vim.uv.cwd())
vim.opt.rtp:prepend(plugin_dir)
vim.opt.hidden = true
vim.opt.swapfile = false

local root = vim.fs.normalize(vim.fn.tempname())
local first = vim.fs.joinpath(root, "Первая вольта")
local second = vim.fs.joinpath(root, "second")
local nested = vim.fs.joinpath(first, "nested")
local outside = vim.fs.joinpath(root, "outside")

for _, directory in ipairs({ first, second, nested, outside }) do
    vim.fn.mkdir(directory, "p")
end

local workspace = require("orgsidian.workspace")
local config = require("orgsidian.config")
local original_read = vim.secure.read
local notifications = {}
local denied = {}
local reads = 0

vim.notify = function(message, level)
    notifications[#notifications + 1] = { message = tostring(message), level = level }
end

-- Trust behavior is tested separately against the real isolated trust database.
vim.secure.read = function(path)
    reads = reads + 1

    if not denied[path] then
        return table.concat(vim.fn.readfile(path), "\n") .. "\n"
    end
end

local function write(directory, lines)
    local path = vim.fs.joinpath(directory, ".orgsidian.lua")
    vim.fn.writefile(lines, path)

    return path
end

local naming = function(title)
    return title
end

local baseline = {
    obsidian = {
        notes_subdir = "Global",
        templates = { folder = "Templates", substitutions = { retained = naming, override = "base" } },
        note_id_func = naming,
        frontmatter = { enabled = true },
    },
    orgmode = {
        org_agenda_files = { "base-one.org", "base-two.org" },
        org_capture_templates = { { key = "a" }, { key = "b" } },
    },
    formatter = { format_on_save = false },
    sync = { enabled = false, repo = "global-repo", branch = "main" },
    visual = { highlights = { Example = { bold = true } } },
}
config.setup(baseline)
local global_options = config.options

-- Missing files use a fresh global snapshot and do not consult trust/execute.
local missing, missing_error = workspace.load(first)
assert(missing.status == "missing" and not missing_error)
assert(missing.name == vim.fs.basename(first) and reads == 0)
assert(vim.deep_equal(missing.options, baseline))
missing.options.obsidian.templates.folder = "Mutated caller copy"
assert(config.options.obsidian.templates.folder == "Templates")

-- Maps inherit defaults; lists replace; false and Lua functions retain meaning.
local first_path = write(first, {
    "local vault = ...",
    "vim.g.workspace_first_executions = (vim.g.workspace_first_executions or 0) + 1",
    "return {",
    '    name = "Work",',
    "    obsidian = {",
    '        notes_subdir = "Notes",',
    '        templates = { substitutions = { override = "local" } },',
    "        frontmatter = { enabled = false },",
    "        note_id_func = function(title) return title or vault.root end,",
    "    },",
    '    orgmode = { org_agenda_files = { "Tasks/**/*.org" }, org_capture_templates = {} },',
    "    formatter = { format_on_save = true },",
    "    sync = { enabled = true },",
    "}",
})

local loaded, loaded_error = workspace.load(first)
assert(loaded.status == "loaded" and not loaded_error)
assert(loaded.name == "Work" and loaded.config_path == first_path)
assert(loaded.options.obsidian.notes_subdir == "Notes")
assert(loaded.options.obsidian.templates.folder == "Templates")
assert(loaded.options.obsidian.templates.substitutions.retained == naming)
assert(loaded.options.obsidian.templates.substitutions.override == "local")
assert(loaded.options.obsidian.frontmatter.enabled == false)
assert(loaded.options.obsidian.note_id_func("Title") == "Title")
assert(loaded.options.obsidian.note_id_func() == loaded.root)
assert(vim.deep_equal(loaded.options.orgmode.org_agenda_files, { "Tasks/**/*.org" }))
assert(vim.deep_equal(loaded.options.orgmode.org_capture_templates, {}))
assert(loaded.options.formatter.format_on_save)
assert(loaded.options.sync.repo == "global-repo" and loaded.options.sync.enabled)
assert(loaded.options.visual.highlights.Example.bold)
assert(config.options == global_options and vim.deep_equal(config.options, baseline))
assert(vim.g.workspace_first_executions == 1)

local callback = loaded.options.obsidian.note_id_func
loaded.options.obsidian.templates.substitutions.override = "Mutated"
loaded.options.orgmode.org_agenda_files[1] = "Mutated.org"

local cached = workspace.load(first .. "/.")
assert(cached.options.obsidian.templates.substitutions.override == "local")
assert(cached.options.orgmode.org_agenda_files[1] == "Tasks/**/*.org")
assert(cached.options.obsidian.note_id_func == callback)
assert(vim.g.workspace_first_executions == 1 and reads == 1)

-- Canonical aliases share code results; independent/nested vaults never inherit.
if vim.fn.has("win32") == 1 then
    workspace.load(first:upper())
    assert(vim.g.workspace_first_executions == 1 and reads == 1)
end

write(second, { 'return { name = "Second", obsidian = { templates = { folder = "Other" } } }' })
write(nested, { 'return { name = "Nested", obsidian = { notes_subdir = "Nested notes" } }' })
local other = workspace.load(second)
local child = workspace.load(nested)

assert(other.options.obsidian.notes_subdir == "Global")
assert(other.options.obsidian.templates.folder == "Other")
assert(other.options.obsidian.frontmatter.enabled)
assert(child.options.obsidian.notes_subdir == "Nested notes")
assert(child.options.obsidian.templates.folder == "Templates")
assert(workspace.load(first).options.obsidian.notes_subdir == "Notes")

-- New global defaults remerge without executing an unchanged local file again.
local changed = vim.deepcopy(baseline)
changed.obsidian.templates.folder = "New global templates"
config.setup(changed)

assert(workspace.load(first).options.obsidian.templates.folder == "New global templates")
assert(vim.g.workspace_first_executions == 1)
config.setup(baseline)

-- Discovery is still explicit/current-stage: file markers work when configured.
config.setup(vim.tbl_extend("force", baseline, {
    vault = { marker = ".orgsidian.lua", marker_type = "file" },
}))
local buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(buf, vim.fs.joinpath(first, "Notes/unsaved.org"))
vim.api.nvim_set_current_buf(buf)
vim.cmd.cd(vim.fn.fnameescape(second))

assert(workspace.for_buffer(buf).name == "Work")
assert(config.for_buffer(buf).obsidian.notes_subdir == "Notes")
vim.api.nvim_buf_set_name(buf, vim.fs.joinpath(nested, "unsaved.md"))
assert(workspace.for_buffer(buf).name == "Nested")
vim.api.nvim_buf_set_name(buf, vim.fs.joinpath(outside, "plain.md"))
assert(workspace.for_buffer(buf) == nil)
assert(vim.deep_equal(config.for_buffer(buf), config.options))
vim.bo[buf].buftype = "nofile"
assert(workspace.for_buffer(buf) == nil)
vim.api.nvim_buf_delete(buf, { force = true })
config.setup(baseline)

-- Read the approved bytes, even if the path changes after secure.read returns.
local secure_snapshot = vim.secure.read
vim.secure.read = function(path)
    local contents = secure_snapshot(path)
    write(first, { 'error("The file changed after trust", 0)' })

    return contents
end

local approved = workspace.reload(first)
assert(approved.status == "loaded" and approved.name == "Work")
vim.secure.read = secure_snapshot

-- Trust/file callbacks can resolve the same root without duplicate execution.
local read_snapshot = vim.secure.read
local reentered = 0
vim.secure.read = function(path)
    reentered = reentered + 1

    local pending = workspace.load(first)
    local forced = workspace.reload(first)
    assert(pending.status == "loading" and forced.status == "loading")
    assert(pending.options.obsidian.notes_subdir == "Notes")

    return read_snapshot(path)
end

write(first, { 'return { obsidian = { notes_subdir = "Notes" } }' })
assert(workspace.reload(first).status == "loaded")
assert(reentered == 1)
vim.secure.read = read_snapshot

-- Syntax/runtime/shape failures preserve the last good options only in this root.
local invalid_cases = {
    { "return {" },
    { 'error("Runtime failure", 0)' },
    { "return false" },
    { 'return { name = "" }' },
    { "return { orgmode = false }" },
    { 'return { formatter = { format_on_save = "yes" } }' },
    { 'return { sync = { enabled = "yes" } }' },
    { "return { sync = { branch = false } }" },
    { "return { plugins = {} }" },
    { 'return { vault = { marker = "other" } }' },
    { "return { visual = {} }" },
    { "return { obsidian = { workspaces = {} } }" },
    { "local loop = {}; loop.self = loop; return { obsidian = loop }" },
}

for _, lines in ipairs(invalid_cases) do
    write(first, lines)
    local failed, err = workspace.reload(first)

    assert(failed.status == "fallback" and err and failed.error == err)
    assert(err:find(first_path, 1, true), err)
    assert(failed.options.obsidian.notes_subdir == "Notes")
    assert(workspace.load(second).options.obsidian.notes_subdir == "Global")
    assert(vim.deep_equal(config.options, baseline))
end

local count = #notifications
workspace.load(first)
workspace.load(first)
assert(#notifications == count, "Cached failures must not repeat notifications")

workspace.clear(first)
local first_failure = workspace.load(first)
assert(first_failure.status == "error" and first_failure.options.obsidian.notes_subdir == "Global")

-- Trust refusal never executes code or reuses an earlier trusted local snapshot.
write(first, { 'return { obsidian = { notes_subdir = "Trusted" } }' })
assert(workspace.reload(first).options.obsidian.notes_subdir == "Trusted")
denied[first_path] = true
write(first, { "vim.g.workspace_untrusted_executed = true; return {}" })

local untrusted = workspace.reload(first)
assert(untrusted.status == "untrusted" and not untrusted.error)
assert(untrusted.options.obsidian.notes_subdir == "Global")
assert(not vim.g.workspace_untrusted_executed)
denied[first_path] = nil

-- File changes invalidate the cache; BOM, removal and explicit reload work.
write(first, { 'return { name = "Changed automatically", obsidian = { notes_subdir = "Changed" } }' })
assert(workspace.load(first).name == "Changed automatically")
write(first, { '\239\187\191return { name = "BOM" }' })
assert(workspace.load(first).name == "BOM")
assert(vim.fn.delete(first_path) == 0)
assert(workspace.load(first).status == "missing")
assert(workspace.load(first).options.obsidian.notes_subdir == "Global")

vim.fn.mkdir(first_path)
assert(workspace.reload(first).status == "error")
assert(vim.fn.delete(first_path, "d") == 0)

write(first, { "vim.g.workspace_reload_count = (vim.g.workspace_reload_count or 0) + 1; return {}" })
workspace.load(first)
workspace.load(first)
assert(vim.g.workspace_reload_count == 1)
workspace.reload(first)
assert(vim.g.workspace_reload_count == 2)
workspace.clear()
workspace.load(first)
assert(vim.g.workspace_reload_count == 3)

-- Inline workspaces have no marker or trust requirement. A Lua file can still
-- override specific fields, while a denied file falls back to the inline ones.
local inline = vim.deepcopy(baseline)
inline.vault = {
    workspaces = {
        [outside] = {
            name = "Inline vault",
            obsidian = { notes_subdir = "Inline notes" },
            orgmode = { org_agenda_files = {} },
        },
    },
}
config.setup(inline)

local before_inline = reads
assert(require("orgsidian.vault").find_root_for_dir(outside) == outside)
local inline_context = workspace.load(outside)
assert(inline_context.status == "missing" and reads == before_inline)
assert(inline_context.name == "Inline vault" and inline_context.options.obsidian.notes_subdir == "Inline notes")
assert(vim.tbl_isempty(inline_context.options.orgmode.org_agenda_files))

local inline_file = write(outside, { 'return { obsidian = { notes_subdir = "Lua notes" } }' })
local overridden = workspace.load(outside)
assert(overridden.name == "Inline vault" and overridden.options.obsidian.notes_subdir == "Lua notes")
denied[inline_file] = true
assert(workspace.reload(outside).options.obsidian.notes_subdir == "Inline notes")

assert(package.loaded.obsidian == nil and package.loaded.orgmode == nil)
vim.secure.read = original_read
vim.cmd.cd(vim.fn.fnameescape(plugin_dir))
assert(vim.uv.fs_realpath(root) and vim.fs.basename(root) ~= "")
vim.fn.delete(root, "rf")
print("PASS: trusted Lua settings API, isolated merge/cache, functions, roots and last-good recovery")
