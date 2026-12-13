-- Requires installed native plugins under stdpath("data")/lazy; no downloads.
-- nvim --headless -u NONE -i NONE -l tests/navigation.lua
local plugin_dir = assert(vim.uv.cwd())
vim.opt.rtp:prepend(plugin_dir)
vim.opt.swapfile = false
vim.opt.shadafile = "NONE"
vim.opt.loadplugins = true
vim.opt.hidden = true
vim.g.mapleader = " "
vim.cmd("filetype plugin on")

local root = vim.fn.tempname()
local vault = vim.fs.joinpath(root, "vault")
local nested = vim.fs.joinpath(vault, "nested")
local other = vim.fs.joinpath(root, "other")

for _, dir in ipairs({ vault, nested, other }) do
    vim.fn.mkdir(vim.fs.joinpath(dir, ".obsidian"), "p")
end

local function write(relative, lines, dir)
    local path = vim.fs.joinpath(dir or vault, relative)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(lines, path)

    return path
end

local note = write("Notes/Описание.md", {
    "# Описание",
    "",
    "## Раздел с деталями",
    "Text",
    "",
    "Block text ^details",
    "",
    "```md",
    "## Fake",
    "```",
    "",
    "## Parent",
    "### Child",
    "",
    "Setext",
    "======",
    "",
    "## Duplicate",
    "",
    "## Duplicate",
})
local tasks = write("Work/Задачи.org", {
    "#+title: Tasks",
    "* TODO [#A] Подготовить место :setup:",
    ":PROPERTIES:",
    ":ID: task-123",
    ":CUSTOM_ID: prepare-place",
    ":END:",
    "Body",
    "* DONE Other",
    "* TODO Duplicate",
    "* TODO Duplicate",
})
local source_md = write("Notes/Start.md", { "# Start" })
local source_org = write("Work/Start.org", { "* Start" })
write("hidden.org", { "* TODO Hidden", ":PROPERTIES:", ":ID: hidden-id", ":END:" }, nested)
write("other.org", { "* TODO Other", ":PROPERTIES:", ":ID: other-id", ":END:" }, other)
write("one/Same.org", { "* First" })
write("two/Same.org", { "* Second" })
write("Work/A # file.org", { "* Encoded" })
write("Notes/Start.md", { "# Other vault" }, other)
local outside = write("outside.md", { "# Outside" }, root)

local messages = {}

vim.notify = function(message, level)
    messages[#messages + 1] = { message = tostring(message), level = level }
end

local plugin_root = vim.fs.joinpath(vim.fn.stdpath("data"), "lazy")
vim.opt.rtp:prepend(vim.fs.joinpath(plugin_root, "lazy.nvim"))
local bundle = {
    dir = plugin_dir,
    name = "orgsidian",
    dependencies = {
        "obsidian-nvim/obsidian.nvim",
        "nvim-orgmode/orgmode",
    },
    opts = {
        orgmode = {
            org_agenda_files = { vim.fs.joinpath(vault, "**/*.org") },
        },
    },
}

local telescope = {
    "nvim-telescope/telescope.nvim",
    dependencies = { "nvim-lua/plenary.nvim" },
    opts = {},
}

require("lazy").setup({ bundle, telescope }, {
    root = plugin_root,
    lockfile = vim.fs.joinpath(root, "lazy-lock.json"),
    install = { missing = false },
    checker = { enabled = false },
    change_detection = { enabled = false },
    readme = { enabled = false },
    performance = { cache = { enabled = false }, rtp = { reset = false } },
})

local navigation = require("orgsidian.navigation")
local links = require("orgsidian.link")
local paths = require("orgsidian.paths")
-- Both dependencies are explicitly installed for this test. Exercise the
-- crossing with Obsidian available before its native setup.
navigation.setup()

local function open(path)
    vim.cmd.edit(vim.fn.fnameescape(path))

    return vim.api.nvim_get_current_buf()
end

local function at(path, row)
    assert(paths.canonical(vim.api.nvim_buf_get_name(0)) == paths.canonical(path), vim.api.nvim_buf_get_name(0))
    assert(vim.api.nvim_win_get_cursor(0)[1] == row, vim.inspect(vim.api.nvim_win_get_cursor(0)))
end

local function resolve(raw, from, path, row)
    local parsed = from == "markdown" and links.markdown(raw) or links.parse(raw)
    local matches, err = navigation.resolve(parsed, from)

    assert(matches and #matches == 1, vim.inspect({ matches = matches, err = err, raw = raw }))
    assert(paths.canonical(vim.uri_to_fname(matches[1].uri)) == paths.canonical(path), vim.inspect(matches))
    assert(matches[1].range.start.line == row - 1, vim.inspect(matches))
end

local function broken(raw, from)
    local parsed = from == "markdown" and links.markdown(raw) or links.parse(raw)
    local matches, err = navigation.resolve(parsed, from)

    assert(matches and #matches == 0 and err, vim.inspect({ matches = matches, err = err, raw = raw }))
end

-- Org-to-Markdown also works before the host configures native Obsidian.
open(source_org)
local select = vim.ui.select
local choices

vim.ui.select = function(items, opts, choose)
    choices = items
    assert(opts.format_item(items[2]):find(":20", 1, true))
    choose(items[2])
end

require("orgmode").instance().links:follow("file:../Notes/Описание.md::#Duplicate")
at(note, 20)
assert(#choices == 2)
assert(not (Obsidian and Obsidian.opts))

vim.ui.select = select

assert(require("orgsidian").setup({
    obsidian = {
        workspaces = { { name = "Tests", path = vault, strict = true } },
        legacy_commands = false,
        ui = { enable = false },
        frontmatter = { enabled = false },
        picker = { name = "telescope.nvim" },
    },
}))

-- Cross-format resolution is independent of the user's configuration.
assert(package.loaded["features.orgsidian"] == nil)
assert(package.loaded["config.obsidian"] == nil)
assert(package.loaded["config.orgmode.workspace"] == nil)

local md_buf = open(source_md)

-- Direct Org paths load their target without discovering the whole vault.
local OrgFiles = require("orgmode.files")
local load_all, load_one = OrgFiles.load_sync, OrgFiles.load_file_sync
local full_loads, target_loads = 0, {}

OrgFiles.load_sync = function(self, ...)
    full_loads = full_loads + 1

    return load_all(self, ...)
end

OrgFiles.load_file_sync = function(self, path, ...)
    target_loads[#target_loads + 1] = paths.canonical(path)

    return load_one(self, path, ...)
end

resolve("[[Work/Задачи.org]]", "markdown", tasks, 1)
resolve("[Task](../Work/Задачи.org#Подготовить%20место)", "markdown", tasks, 2)
resolve("[File URI](" .. vim.uri_from_fname(tasks) .. "#prepare-place)", "markdown", tasks, 2)
broken("[Missing](../Work/Missing.org#Task)", "markdown")
assert(full_loads == 0, "A direct path triggered a full OrgFiles load")
assert(vim.deep_equal(target_loads, { paths.canonical(tasks), paths.canonical(tasks), paths.canonical(tasks) }))
OrgFiles.load_sync, OrgFiles.load_file_sync = load_all, load_one

-- The search is still available when an ID or a short wiki name needs it.
resolve("[Task](id:task-123)", "markdown", tasks, 2)
assert(#navigation.resolve(links.markdown("[[Same.org]]"), "markdown") == 2)

resolve("[[Задачи.org#prepare-place|Task]]", "markdown", tasks, 2)
resolve("[[Задачи.org::*Подготовить место]]", "markdown", tasks, 2)
resolve("[[id:task-123|Task]]", "markdown", tasks, 2)
resolve("[Encoded](../Work/A%20%23%20file.org)", "markdown", vim.fs.joinpath(vault, "Work/A # file.org"), 1)
assert(navigation.resolve(links.markdown("[[Описание#Раздел с деталями]]"), "markdown") == nil)
assert(navigation.resolve(links.markdown("[Web](https://example.com/a.org)"), "markdown") == nil)
broken("[[Missing.org#Task]]", "markdown")
broken("[[Задачи.org#Missing]]", "markdown")
broken("[Task](id:hidden-id)", "markdown")
broken("[Task](id:other-id)", "markdown")
broken("[[nested/hidden.org]]", "markdown")
assert(#navigation.resolve(links.markdown("[[Задачи.org#Duplicate]]"), "markdown") == 2)

-- Direct headings and IDs both resolve against unsaved edits.
local task_buf = open(tasks)
local original_heading = vim.api.nvim_buf_get_lines(task_buf, 1, 2, false)
vim.api.nvim_buf_set_lines(task_buf, 1, 2, false, { "* TODO Unsaved title" })
vim.api.nvim_buf_set_lines(task_buf, 3, 4, false, { ":ID: unsaved-id" })
open(source_md)
resolve("[[Work/Задачи.org#Unsaved title]]", "markdown", tasks, 2)
resolve("[Task](id:unsaved-id)", "markdown", tasks, 2)
broken("[Task](id:task-123)", "markdown")
vim.api.nvim_buf_set_lines(task_buf, 1, 2, false, original_heading)
vim.api.nvim_buf_set_lines(task_buf, 3, 4, false, { ":ID: task-123" })
vim.bo[task_buf].modified = false

-- Org-to-Markdown targets use native headings and block semantics.
local org_buf = open(source_org)
resolve("file:../Notes/Описание.md", "org", note, 1)
resolve("file:../Notes/Описание.md::#Раздел с деталями", "org", note, 3)
resolve("file:../Notes/Описание.md#раздел-с-деталями", "org", note, 3)
resolve("file:../Notes/Описание.md::#^details", "org", note, 6)
resolve("file:../Notes/Описание.md::#Parent#Child", "org", note, 13)
resolve("file:../Notes/Описание.md::#Setext", "org", note, 15)
resolve("file:../Notes/Описание.md::3", "org", note, 3)
broken("file:../Notes/Описание.md::#Fake", "org")
broken("file:../Notes/Описание.md::#Missing", "org")
assert(#navigation.resolve(links.parse("file:../Notes/Описание.md::#Duplicate"), "org") == 2)
assert(navigation.resolve(links.parse("id:task-123"), "org") == nil)
assert(navigation.resolve(links.parse("file:Задачи.org::*Other"), "org") == nil)
assert(navigation.resolve(links.parse("https://example.com/note.md"), "org") == nil)

-- Org's real service handles the crossing and keeps the native Org -> Org path.
local service = require("orgmode").instance().links
local org_follow = service.follow
local definition_handler = require("obsidian.lsp.handlers._definition")
local definition_follow = definition_handler.follow_link
local command = require("obsidian.commands").commands.follow_link
local command_follow = command.func

navigation.attach_org(service)
navigation.attach_obsidian()
navigation.setup()
navigation.setup()

assert(service.follow == org_follow)
assert(definition_handler.follow_link == definition_follow)
assert(command.func == command_follow)
assert(#vim.api.nvim_get_autocmds({ group = "OrgsidianNavigation" }) == 2)

service:follow("file:../Notes/Описание.md::#Раздел с деталями")
at(note, 3)
vim.cmd("normal! \15") -- Ctrl-O returns to the source.
at(source_org, 1)
service:follow("file:Задачи.org::*Other")
at(tasks, 8)
open(source_org)
service:follow("id:task-123")
at(tasks, 2)

-- Optional host callbacks supply services without taking over resolution.
open(source_md)
local config = require("orgsidian.config")
local files = require("orgsidian.navigation.files").get(md_buf, vault)
local callbacks = {}

config.options.navigation = {
    org_files = function(buf, vault_root)
        callbacks.org = { buf = buf, root = vault_root }

        return files
    end,
    prepare_markdown = function(buf)
        callbacks.markdown = buf
    end,
}

resolve("[Task](id:task-123)", "markdown", tasks, 2)
assert(callbacks.org.buf == md_buf)
assert(paths.canonical(callbacks.org.root) == paths.canonical(vault))

open(source_org)
resolve("file:../Notes/Описание.md::#Setext", "org", note, 15)
assert(callbacks.markdown == org_buf)

config.options.navigation = nil

-- Existing Org open-at-point and the new gf mapping share that same service.
open(source_org)
vim.api.nvim_buf_set_lines(
    org_buf,
    0,
    -1,
    false,
    { "* Start", "[[file:../Notes/Описание.md::#Setext][Section]]" }
)
vim.api.nvim_win_set_cursor(0, { 2, 8 })
vim.treesitter.get_parser(org_buf, "org"):parse()
require("orgmode").action("org_mappings.open_at_point")
assert(
    vim.wait(3000, function()
        return paths.canonical(vim.api.nvim_buf_get_name(0)) == paths.canonical(note)
    end, 10),
    vim.inspect(messages)
)
at(note, 15)
open(source_org)
vim.api.nvim_win_set_cursor(0, { 2, 8 })
local gf = vim.fn.maparg("gf", "n", false, true)
assert(gf.callback and gf.desc == "Org: Go to file/link (Orgsidian)", vim.inspect(gf))
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>gf", true, false, true), "xt", false)
assert(
    vim.wait(3000, function()
        return paths.canonical(vim.api.nvim_buf_get_name(0)) == paths.canonical(note)
    end, 10),
    vim.inspect({ messages = messages, error = vim.v.errmsg })
)
at(note, 15)

-- A plain filename follows native gf. Returning its keys keeps Vim's short
-- missing-file errors outside the Lua callback (no E5108 stack trace).
open(source_org)
vim.api.nvim_buf_set_lines(org_buf, 0, -1, false, { "Описание.md" })
vim.treesitter.get_parser(org_buf, "org"):parse()
vim.api.nvim_win_set_cursor(0, { 1, 0 })
local saved_path = vim.bo.path
vim.bo.path = vim.fs.joinpath(vault, "Notes")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>gf", true, false, true), "xt", false)
assert(paths.canonical(vim.api.nvim_buf_get_name(0)) == paths.canonical(note))
vim.bo[org_buf].path = saved_path
open(source_org)
vim.api.nvim_buf_set_lines(org_buf, 0, -1, false, { "missing-orgsidian-file" })
vim.treesitter.get_parser(org_buf, "org"):parse()
assert(vim.fn.maparg("gf", "n", false, true).expr == 1)
assert(navigation.org_gf() == "gf")
vim.v.errmsg = ""
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>gf", true, false, true), "xt", false)
assert(vim.v.errmsg:match("^E447:"), vim.v.errmsg)
assert(not vim.v.errmsg:find("E5108", 1, true), vim.v.errmsg)
assert(paths.canonical(vim.api.nvim_buf_get_name(0)) == paths.canonical(source_org))

-- Markdown uses the actual obsidian-ls definition path, preserving native MD links.
open(source_md)
assert(
    vim.wait(5000, function()
        local clients = vim.lsp.get_clients({ bufnr = md_buf, name = "obsidian-ls" })
        return #clients == 1 and clients[1].initialized
    end, 10),
    vim.inspect(messages)
)
local client = vim.lsp.get_clients({ bufnr = md_buf, name = "obsidian-ls" })[1]
assert(#vim.lsp.get_clients({ bufnr = md_buf }) == 1)

local function definition(raw)
    vim.api.nvim_buf_set_lines(md_buf, 0, -1, false, { raw })
    vim.api.nvim_win_set_cursor(0, { 1, 3 })
    local response = client:request_sync("textDocument/definition", {
        textDocument = { uri = vim.uri_from_bufnr(md_buf) },
        position = { line = 0, character = 3 },
    }, 5000, md_buf)
    assert(response and not response.err, vim.inspect(response))

    return response.result
end

local locations = definition("[[Задачи.org#prepare-place]]")
assert(#locations == 1 and locations[1].range.start.line == 1, vim.inspect(locations))
locations = definition("[[Описание#Раздел с деталями]]")
assert(#locations == 1 and locations[1].range.start.line == 2, vim.inspect(locations))
locations = definition("`[[Задачи.org#prepare-place]]`")
assert(#locations == 0, vim.inspect(locations))
locations = definition("[[Missing.org]]")
assert(#locations == 0)
assert(vim.uv.fs_stat(vim.fs.joinpath(vault, "Missing.org.md")) == nil)
definition("[[Задачи.org#prepare-place]]")
vim.cmd("Obsidian follow_link")
assert(vim.wait(3000, function()
    return paths.canonical(vim.api.nvim_buf_get_name(0)) == paths.canonical(tasks)
end, 10))
at(tasks, 2)

-- The actual command must keep two headings in one file (the stock command
-- deduplicates by filename). Telescope selection opens the selected occurrence.
open(source_md)
definition("[[Задачи.org#Duplicate]]")
vim.cmd("Obsidian follow_link")
assert(
    vim.wait(3000, function()
        return vim.bo.filetype == "TelescopePrompt"
    end, 10),
    vim.inspect(messages)
)
local picker = require("telescope.actions.state").get_current_picker(vim.api.nvim_get_current_buf())
assert(vim.wait(3000, function()
    return picker.manager and picker.manager:num_results() == 2
end, 10))
require("telescope.actions").move_selection_next(vim.api.nvim_get_current_buf())
vim.fn.maparg("<CR>", "i", false, true).callback()
assert(
    vim.wait(3000, function()
        return paths.canonical(vim.api.nvim_buf_get_name(0)) == paths.canonical(tasks)
    end, 10),
    vim.inspect(messages)
)
at(tasks, 10)

-- Missing cross-format commands warn without opening a picker or creating a file.
open(source_md)
definition("[[Missing.org]]")
vim.cmd("Obsidian follow_link")
at(source_md, 1)
assert(messages[#messages].message:find("Link target not found", 1, true))

-- Native Markdown gf still reaches a note through the existing mapping.
definition("[[Задачи.org#prepare-place]]")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>gf", true, false, true), "xt", false)
assert(vim.wait(3000, function()
    return paths.canonical(vim.api.nvim_buf_get_name(0)) == paths.canonical(tasks)
end, 10))
at(tasks, 2)

-- Native split strategy is preserved for cross-format command jumps.
open(source_md)
definition("[[Задачи.org#prepare-place]]")
local window_count = #vim.api.nvim_list_wins()

vim.cmd("Obsidian follow_link vsplit_force")
at(tasks, 2)
assert(#vim.api.nvim_list_wins() == window_count + 1)
vim.cmd.close()

-- Quarto source buffers use the same crossing resolver and gf mapping.
local quarto = write("Notes/Start.qmd", { "[[Задачи.org#prepare-place]]" })
open(quarto)
vim.bo.filetype = "quarto"

assert(vim.fn.maparg("gf", "n", false, true).buffer == 1)
resolve("[[Задачи.org#prepare-place]]", "markdown", tasks, 2)

-- Losing the marker removes only our mapping; a user's replacement survives.
assert(vim.fn.delete(vim.fs.joinpath(vault, ".obsidian"), "d") == 0)
vim.api.nvim_exec_autocmds("BufEnter", { buffer = 0 })
assert(vim.fn.maparg("gf", "n", false, true).buffer ~= 1)

vim.fn.mkdir(vim.fs.joinpath(vault, ".obsidian"), "p")
vim.api.nvim_exec_autocmds("BufEnter", { buffer = 0 })
assert(vim.fn.maparg("gf", "n", false, true).buffer == 1)

local function custom_gf() end
vim.keymap.set("n", "gf", custom_gf, { buffer = true })
assert(vim.fn.delete(vim.fs.joinpath(vault, ".obsidian"), "d") == 0)
vim.api.nvim_exec_autocmds("BufEnter", { buffer = 0 })
assert(vim.fn.maparg("gf", "n", false, true).callback == custom_gf)
vim.fn.mkdir(vim.fs.joinpath(vault, ".obsidian"), "p")

-- A move is picked up by the next ID lookup; other/nested vaults stay isolated.
open(source_md)
local moved = vim.fs.joinpath(vault, "Work/Moved.org")
vim.cmd.bwipeout({ args = { tostring(task_buf) }, bang = true })
assert(vim.uv.fs_rename(tasks, moved))
resolve("[Task](id:task-123)", "markdown", moved, 2)
open(vim.fs.joinpath(other, "Notes/Start.md"))
broken("[Task](id:task-123)", "markdown")
open(outside)
assert(navigation.resolve(links.markdown("[Task](id:task-123)"), "markdown") == nil)

for _, message in ipairs(messages) do
    assert(message.level ~= vim.log.levels.ERROR, message.message)
end

for _, attached in ipairs(vim.lsp.get_clients()) do
    attached:stop(true)
end

vim.cmd("%bwipeout!")
vim.cmd.cd(vim.fn.fnameescape(plugin_dir))
assert(vim.uv.fs_realpath(root) and vim.fs.basename(root) ~= "")
vim.fn.delete(root, "rf")
print("Orgsidian cross-format navigation integration tests passed")
