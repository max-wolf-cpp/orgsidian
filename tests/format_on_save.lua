-- Requires installed native plugins; run: nvim --headless -u NONE -i NONE -l tests/format_on_save.lua
local plugin_dir = assert(vim.uv.cwd())
vim.opt.rtp:prepend(plugin_dir)
vim.opt.swapfile = false
vim.opt.hidden = true
vim.opt.loadplugins = true
vim.g.mapleader = " "
vim.cmd("filetype plugin on")

local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")

local path = vim.fs.joinpath(root, "Save.org")
local source = {
    "* DONE Task :tag-with-hyphens:работа:",
    "SCHEDULED: <2026-10-21 Wed> DEADLINE: <2026-10-30 Fri> CLOSED: [2026-10-21 Wed 10:32]",
    ":LOGBOOK:",
    "CLOCK: [2026-10-20 Tue 10:00]--[2026-10-20 Tue 11:30] => 0:00",
    ":END:",
    "A long paragraph " .. string.rep("must keep its original line. ", 8),
    "| Name | Hours |",
    "| A | 1 |",
    "| Longer | 20 |",
    "#+begin_src org",
    "* Example :leave-unchanged:",
    "| do | not | format |",
    "#+end_src",
}
vim.fn.writefile(source, path)

local messages = {}

vim.notify = function(message, level)
    messages[#messages + 1] = { message = tostring(message), level = level }
end

dofile(vim.fs.joinpath(plugin_dir, "tests/helpers/native.lua")).setup({
    plugin_dir = plugin_dir,
    runtime = root,
    vaults = { root },
    orgmode = { org_tags_column = 79 },
})

local formatter = require("orgsidian.formatter")
local plugin = require("orgsidian")

-- A normal write leaves structure untouched unless explicitly enabled.
vim.cmd.edit(vim.fn.fnameescape(path))
local buf = vim.api.nvim_get_current_buf()
assert(require("orgsidian.vault").find_root(buf) == nil, "Editing helpers work outside vaults")
assert(vim.bo.formatexpr:find("orgsidian.formatter", 1, true))
vim.cmd.write()

assert(vim.deep_equal(vim.fn.readfile(path), source))
assert(not vim.bo[buf].modified)

-- Enabling the public setting formats before the write, preserving view/source.
assert(plugin.setup({ formatter = { format_on_save = true } }))
vim.bo.textwidth = 20
vim.wo.foldmethod = "manual"
vim.cmd("3,5fold")
vim.api.nvim_win_set_cursor(0, { 2, 4 })
local view = vim.fn.winsaveview()
local folded = vim.fn.foldclosed(3)
vim.cmd.write()

local formatted = vim.fn.readfile(path)
local prefix, tags = formatted[1]:match("^(.-)(:tag%-with%-hyphens:работа:)$")

assert(tags and vim.fn.strdisplaywidth(prefix) == 79, formatted[1])
assert(formatted[4]:find("=> 1:30", 1, true), formatted[4])
assert(vim.fn.strdisplaywidth(formatted[7]) == vim.fn.strdisplaywidth(formatted[9]))
assert(#formatted == #source)

for _, row in ipairs({ 2, 3, 5, 6, 10, 11, 12, 13 }) do
    assert(formatted[row] == source[row], "Unexpected change to source line " .. row)
end

assert(vim.deep_equal(view, vim.fn.winsaveview()))
assert(vim.fn.foldclosed(3) == folded)
assert(not vim.bo[buf].modified)
assert(vim.deep_equal(formatted, vim.api.nvim_buf_get_lines(buf, 0, -1, false)))

-- Repeated setup/write is idempotent and leaves only one pre-write hook.
local tick = vim.api.nvim_buf_get_changedtick(buf)
assert(plugin.setup({ formatter = { format_on_save = true } }))
assert(#vim.api.nvim_get_autocmds({ group = "OrgsidianFormatter", event = "BufWritePre" }) == 1)
vim.cmd.write()

assert(vim.api.nvim_buf_get_changedtick(buf) == tick)
assert(vim.deep_equal(vim.fn.readfile(path), formatted))

-- The target buffer may be hidden; current Markdown/text content stays intact.
local other = vim.fs.joinpath(root, "Current.txt")
vim.fn.writefile({ "Current buffer is untouched" }, other)
vim.cmd.edit(vim.fn.fnameescape(other))
local current = vim.api.nvim_get_current_buf()
vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
vim.api.nvim_exec_autocmds("BufWritePre", { buffer = buf })

assert(vim.api.nvim_get_current_buf() == current)
assert(vim.api.nvim_get_current_line() == "Current buffer is untouched")
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), formatted))
assert(not vim.bo[current].modified)

vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
vim.cmd.wall()
assert(vim.deep_equal(vim.fn.readfile(path), formatted))
assert(vim.api.nvim_get_current_buf() == current)

-- Unsupported and non-writable buffers are not modified by the pre-write hook.
vim.api.nvim_buf_set_lines(current, 0, -1, false, source)
vim.api.nvim_exec_autocmds("BufWritePre", { buffer = current })
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(current, 0, -1, false), source))

vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
vim.bo[buf].readonly = true
vim.api.nvim_exec_autocmds("BufWritePre", { buffer = buf })
assert(formatter.document(buf) == false)
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), source))
vim.bo[buf].readonly = false

vim.bo[buf].modifiable = false
vim.api.nvim_exec_autocmds("BufWritePre", { buffer = buf })
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), source))
vim.bo[buf].modifiable = true

-- Turning it off removes save-time edits while keeping manual formatting usable.
assert(plugin.setup({ formatter = { format_on_save = false } }))
vim.cmd.buffer(buf)
vim.cmd.write()
assert(vim.deep_equal(vim.fn.readfile(path), source))
assert(formatter.document())
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), formatted))
assert(vim.bo[buf].modified)
assert(vim.deep_equal(vim.fn.readfile(path), source))

-- Filetype changes remove only our mappings/expression, preserving user changes.
vim.bo.filetype = "text"
assert(not vim.bo.formatexpr:find("orgsidian.formatter", 1, true))
assert(vim.fn.maparg("<leader>of", "n", false, true).buffer ~= 1)

vim.bo.filetype = "org"
assert(vim.bo.formatexpr:find("orgsidian.formatter", 1, true))
vim.bo.formatexpr = "0"
local function custom_format() end
vim.keymap.set("n", "<leader>of", custom_format, { buffer = true })
-- Isolate our detach hook from the native ftplugin undo that resets options.
vim.cmd("noautocmd setlocal filetype=text")
vim.api.nvim_exec_autocmds("FileType", { buffer = buf, group = "OrgsidianFormatter" })

assert(vim.bo.formatexpr == "0")
assert(vim.fn.maparg("<leader>of", "n", false, true).callback == custom_format)

for _, message in ipairs(messages) do
    assert(message.level ~= vim.log.levels.ERROR, message.message)
end

for _, client in ipairs(vim.lsp.get_clients()) do
    client:stop(true)
end

vim.cmd("%bwipeout!")
vim.cmd.cd(vim.fn.fnameescape(plugin_dir))
assert(vim.uv.fs_realpath(root) and vim.fs.basename(root) ~= "")
vim.fn.delete(root, "rf")
print("PASS: optional format on save, real writes, hidden buffers, view, safety guards and lifecycle")
