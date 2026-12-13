-- Run from the plugin root: nvim --headless -u NONE -i NONE -l tests/workspace_runtime.lua
local plugin_dir = assert(vim.uv.cwd())
local root = vim.fn.tempname()
local first = vim.fs.joinpath(root, "First vault")
local second = vim.fs.joinpath(first, "Nested vault")
local outside = vim.fs.joinpath(root, "outside.md")
local messages = {}

vim.opt.rtp:prepend(plugin_dir)
vim.opt.loadplugins = true
vim.opt.hidden = true
vim.opt.swapfile = false
vim.cmd("filetype plugin on")

vim.notify = function(message, level)
    messages[#messages + 1] = { text = message, level = level }
end

vim.secure.read = function(path)
    -- Fixture contents are controlled here. The trust suite covers the real DB.
    return table.concat(vim.fn.readfile(path), "\n")
end

local function settings(vault, name, column, format_on_save)
    local data = {
        name = name,
        obsidian = { notes_subdir = name, templates = { folder = name .. " templates" } },
        orgmode = {
            org_agenda_files = { "Tasks/*.org" },
            org_default_notes_file = "Tasks/inbox.org",
            org_capture_templates = { t = { target = "Tasks/inbox.org", template = "* TODO %?" } },
            org_tags_column = column,
        },
        formatter = { format_on_save = format_on_save },
    }
    local code = "local settings = "
        .. vim.inspect(data)
        .. "\nsettings.obsidian.callbacks = { pre_write_note = function() vim.b.orgsidian_test_writer = Obsidian.opts.notes_subdir end }"
        .. "\nreturn settings"

    vim.fn.writefile(vim.split(code, "\n"), vim.fs.joinpath(vault, ".orgsidian.lua"))
end

local function open(path)
    vim.cmd.edit(vim.fn.fnameescape(path))

    return vim.api.nvim_get_current_buf()
end

for _, vault in ipairs({ first, second }) do
    vim.fn.mkdir(vim.fs.joinpath(vault, "Tasks"), "p")
    vim.fn.writefile({ "* TODO Task :tag:" }, vim.fs.joinpath(vault, "Tasks", "task.org"))
    vim.fn.writefile({ "* Excluded" }, vim.fs.joinpath(vault, "excluded.org"))
    vim.fn.writefile({ "# Note" }, vim.fs.joinpath(vault, "note.md"))
end

settings(first, "First", 40, true)
settings(second, "Nested", 24, false)
vim.fn.writefile({ "# Outside" }, outside)
open(outside)

dofile(vim.fs.joinpath(plugin_dir, "tests/helpers/native.lua")).setup({
    plugin_dir = plugin_dir,
    runtime = root,
    vaults = {},
    managed = true,
    orgmode = { org_agenda_files = {} },
})

assert(not (Obsidian and Obsidian.opts))

-- A failed first workspace falls back to global options and finishes native setup.
local cold = vim.fs.joinpath(root, "Cold vault")
vim.fn.mkdir(cold, "p")
vim.fn.writefile({ "return { obsidian = { notes_subdir = 'Blocked' } }" }, vim.fs.joinpath(cold, ".orgsidian.lua"))
vim.fn.writefile({ "Not a directory." }, vim.fs.joinpath(cold, "Blocked"))
local cold_note = vim.fs.joinpath(cold, "note.md")
vim.fn.writefile({ "# Cold start" }, cold_note)
local cold_buf = open(cold_note)
assert(Obsidian.opts.notes_subdir == nil and vim.b[cold_buf].obsidian_buffer)
assert(require("obsidian.api").find_workspace(cold_note) == Obsidian.workspace)
assert(messages[#messages].text:find("Invalid Obsidian settings", 1, true))

local function assert_workspace(vault, name)
    local canonical = require("orgsidian.paths").canonical
    assert(canonical(tostring(Obsidian.dir)) == canonical(vault))
    assert(Obsidian.opts.notes_subdir == name)

    local config = require("orgmode.config")
    assert(config.org_default_notes_file == vim.fs.joinpath(vault, "Tasks/inbox.org"))
    assert(config.org_capture_templates.t.target == config.org_default_notes_file)

    local files = require("orgmode").instance().files
    files:load_sync(true)
    assert(#files:filenames() == 1)
    assert(canonical(files:filenames()[1]) == canonical(vim.fs.joinpath(vault, "Tasks/task.org")))
end

local first_note = open(vim.fs.joinpath(first, "note.md"))
assert_workspace(first, "First")
assert(vim.b[first_note].obsidian_buffer)

local first_task = open(vim.fs.joinpath(first, "Tasks/task.org"))
local second_note = open(vim.fs.joinpath(second, "note.md"))
assert_workspace(second, "Nested")
assert(vim.b[second_note].obsidian_buffer)

-- Saving hidden files uses the written buffer's vault, then restores selection.
vim.api.nvim_buf_set_lines(first_task, 0, 1, false, { "* TODO Updated :tag:" })
vim.api.nvim_buf_set_lines(first_note, 0, 1, false, { "# Updated" })
vim.cmd.wall()

assert(vim.b[first_note].orgsidian_test_writer == "First")
local line = vim.fn.readfile(vim.api.nvim_buf_get_name(first_task))[1]
assert(vim.fn.strdisplaywidth(assert(line:match("^(.-):tag:$"))) == 40)
assert(vim.wait(2000, function()
    return Obsidian.opts.notes_subdir == "Nested"
end))

-- Reload works from the settings file and keeps the last valid native options.
settings(second, "Updated", 30, true)
open(vim.fs.joinpath(second, ".orgsidian.lua"))
vim.cmd("Orgsidian reload")
assert_workspace(second, "Updated")

vim.fn.writefile({ "return { obsidian = { notes_subdir = false } }" }, vim.fs.joinpath(second, ".orgsidian.lua"))
vim.cmd("Orgsidian reload")
assert(Obsidian.opts.notes_subdir == "Updated")
assert(messages[#messages].text:find("Invalid Obsidian settings", 1, true))

vim.cmd.buffer(first_note)
assert_workspace(first, "First")
vim.cmd.buffer(second_note)
assert(Obsidian.opts.notes_subdir == "Updated")
assert(#vim.api.nvim_get_autocmds({ group = "obsidian_setup", event = "BufEnter", buffer = second_note }) == 1)

-- A valid option can fail on disk after native Workspace.set starts applying it.
local settings_path = vim.fs.joinpath(second, ".orgsidian.lua")
local blocked = vim.fs.joinpath(second, "Blocked")
vim.fn.writefile({ "A file already occupies the notes directory path." }, blocked)
vim.fn.writefile({ "return { obsidian = { notes_subdir = 'Blocked' } }" }, settings_path)
local previous_workspace, previous_dir, previous_options = Obsidian.workspace, Obsidian.dir, Obsidian.opts

local reloaded, failure = pcall(vim.cmd, "Orgsidian reload")
assert(reloaded, failure)
assert(Obsidian.workspace == previous_workspace and Obsidian.dir == previous_dir and Obsidian.opts == previous_options)
assert(require("obsidian.api").find_workspace(vim.api.nvim_buf_get_name(second_note)) == previous_workspace)
local message = messages[#messages].text
assert(message:find("Invalid Obsidian settings", 1, true) and message:find(blocked, 1, true), message)
assert(not message:find("stack traceback", 1, true), message)

local error_count = #messages
vim.cmd.buffer(first_note)
assert_workspace(first, "First")
vim.cmd.buffer(second_note)
assert(Obsidian.workspace == previous_workspace and Obsidian.opts.notes_subdir == "Updated")
assert(#messages == error_count, "Entering the vault retried the rejected settings")

-- An explicit reload retries the same Lua settings after the path is fixed.
assert(vim.uv.fs_rename(blocked, blocked .. ".txt"))
vim.cmd("Orgsidian reload")
assert(Obsidian.opts.notes_subdir == "Blocked")
assert(vim.uv.fs_stat(blocked).type == "directory")

open(outside)
assert(not vim.b.obsidian_buffer)

for _, client in ipairs(vim.lsp.get_clients()) do
    client:stop(true)
end

vim.cmd("%bwipeout!")
vim.cmd.cd(vim.fn.fnameescape(plugin_dir))
assert(vim.uv.fs_realpath(root) and vim.fs.basename(root) ~= "")
vim.fn.delete(root, "rf")
print("PASS: managed vaults, local native options, hidden writes and reload")
