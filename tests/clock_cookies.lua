-- nvim --headless -u NONE -i NONE -l tests/clock_cookies.lua
local plugin_dir = assert(vim.uv.cwd())
vim.opt.rtp:prepend(plugin_dir)
vim.opt.swapfile, vim.opt.hidden, vim.opt.loadplugins = false, true, true
vim.g.mapleader = " "
vim.cmd("filetype plugin on")
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
local function write(name, lines)
    local path = vim.fs.joinpath(root, name)
    vim.fn.writefile(lines, path)

    return path
end

local plain_source = {
    "* Plain task",
    ":LOGBOOK:",
    "CLOCK: [2026-10-20 Tue 10:00]--[2026-10-20 Tue 11:00] => 1:00",
    ":END:",
    "Body text [hh:mm] and [2:00] must remain unchanged.",
    "* Literal =code [hh:mm] text= ~literal [3:00] text~",
    "* Link [[file:Other.org][inside [hh:mm] here]]",
    "* Other markers [t] [:] [1/2] [50%]",
    "#+begin_src org",
    "* Fake [hh:mm]",
    "#+end_src",
}
local plain = write("Plain.org", plain_source)
local marked = write("Marked.org", {
    "* Total [hh:mm] [1/2] [50%] [hh:mm] :project-t5:",
    "** DONE Child without a marker",
    ":LOGBOOK:",
    "CLOCK: [2026-10-20 Tue 10:00]--[2026-10-20 Tue 11:00] => 1:00",
    ":END:",
    "*** Grandchild without a marker",
    ":LOGBOOK:",
    "CLOCK: [2026-10-20 Tue 12:00]--[2026-10-20 Tue 12:30] => 0:30",
    ":END:",
    "* Unmarked active task",
    ":LOGBOOK:",
    "CLOCK: [2026-10-22 Thu 10:00]",
    ":END:",
})
local readonly = write("Readonly.org", { "* Readonly [hh:mm]" })
local typed = write("Typed.org", { "* Type a marker" })
local messages = {}
vim.notify = function(message, level)
    messages[#messages + 1] = { message, level }
end
dofile(vim.fs.joinpath(plugin_dir, "tests/helpers/native.lua")).setup({
    plugin_dir = plugin_dir,
    runtime = root,
    vaults = { root },
    orgmode = { org_tags_column = 79 },
})
local ns = vim.api.nvim_create_namespace("orgmode.clock_totals")
local function open(path)
    vim.cmd.edit(vim.fn.fnameescape(path))

    return vim.api.nvim_get_current_buf()
end

local function settle()
    vim.wait(350, function()
        return false
    end, 10)
end

local function marks(buf)
    return vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
end

local buf = open(plain)
settle()
assert(#marks(buf) == 0 and not vim.bo[buf].modified)
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), plain_source))
buf = open(marked)
assert(
    vim.wait(5000, function()
        return #marks(buf) == 2
    end, 10),
    vim.inspect(messages)
)
local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
assert(line:find("Total [1:30] [1/2] [50%] [1:30]", 1, true), line)
assert(vim.fn.strdisplaywidth(line:match("^(.-):project%-t5:$")) == 79, line)
assert(vim.bo[buf].modified and vim.fn.readfile(marked)[1]:find("[hh:mm]", 1, true))
for _, mark in ipairs(marks(buf)) do
    assert(mark[2] == 0 and mark[4].virt_text_pos == "inline")
end
-- Open intervals without a marked ancestor must not keep the minute timer alive.
vim.uv.walk(function(handle)
    assert(handle:is_closing() or not handle.get_repeat or handle:get_repeat() ~= 60000)
end)
local tick = vim.api.nvim_buf_get_changedtick(buf)
settle()
assert(vim.api.nvim_buf_get_changedtick(buf) == tick, "Our cookie edits must not trigger another write")
vim.cmd("OrgClockUpdate")
assert(vim.api.nvim_buf_get_changedtick(buf) == tick, "Manual recalculation is idempotent")
vim.fn.maparg("<leader>of", "n", false, true).callback()
assert(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == line, "Formatting must preserve time and statistics cookies")
vim.fn.maparg("<leader>oxt", "n", false, true).callback()
assert(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == line)

buf = open(readonly)
vim.bo[buf].readonly = true
settle()
assert(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "* Readonly [hh:mm]" and not vim.bo[buf].modified)
vim.bo[buf].readonly = false
vim.cmd("OrgClockUpdate")
assert(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "* Readonly [0:00]" and vim.bo[buf].modified)

buf = open(typed)
settle()
local mode = vim.fn.mode
vim.fn.mode = function()
    return "i"
end

vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "* Type a marker [hh:mm]" })
settle()
assert(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "* Type a marker [hh:mm]", "Do not rewrite while typing")
vim.fn.mode = mode
vim.api.nvim_exec_autocmds("InsertLeave", { buffer = buf })
assert(vim.wait(5000, function()
    return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "* Type a marker [0:00]"
end, 10))
vim.cmd.undo()
settle()
local restored = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
assert(restored == "* Type a marker" or restored == "* Type a marker [hh:mm]", "Do not fight undo: " .. restored)
vim.cmd.redo()
settle()
assert(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "* Type a marker [0:00]", "Keep redo available")
vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "* Type a marker" })
settle()
assert(#marks(buf) == 0, "Removing a cookie opts out of updates")
vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "* Type a marker [12:34]" })
settle()
assert(
    vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "* Type a marker [0:00]",
    "Numeric cookies remain refreshable"
)
assert(vim.fn.readfile(typed)[1] == "* Type a marker")
for _, message in ipairs(messages) do
    assert(message[2] ~= vim.log.levels.ERROR, tostring(message[1]))
end

vim.cmd("%bwipeout!")
assert(vim.uv.fs_realpath(root) and vim.fs.basename(root) ~= "")
vim.fn.delete(root, "rf")
print("Org opt-in time cookies, literal exclusions, persistence, insert/undo/redo and manual updates passed")
