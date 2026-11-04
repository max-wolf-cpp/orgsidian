-- nvim --headless -u NONE -i NONE -l tests/clock_totals.lua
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

local main = write("Totals.org", {
    "#+title: Logged time",
    "* Project [hh:mm]",
    ":LOGBOOK:",
    "CLOCK: [2026-10-20 Tue 08:00]--[2026-10-20 Tue 08:30] => 9:99", -- Ignore stale suffix.
    ":END:",
    "** DONE Task [hh:mm]",
    ":LOGBOOK:",
    "CLOCK: [2026-10-20 Tue 10:00]--[2026-10-20 Tue 11:00] => 1:00",
    "CLOCK: [2026-10-20 Tue 12:00]--[2026-10-20 Tue 13:30] => 1:30",
    ":END:",
    "*** CANCELLED Nested [hh:mm]",
    ":LOGBOOK:",
    "CLOCK: [2026-10-20 Tue 14:00]--[2026-10-20 Tue 14:45] => 0:45",
    ":END:",
    "** Archived [hh:mm] :ARCHIVE:",
    ":LOGBOOK:",
    "CLOCK: [2026-10-20 Tue 15:00]--[2026-10-20 Tue 15:15] => 0:15",
    ":END:",
    "** DOING Running [hh:mm]",
    ":LOGBOOK:",
    "CLOCK: [2026-10-21 Wed 10:00]",
    ":END:",
    "#+begin_src org",
    "* Fake heading",
    ":LOGBOOK:",
    "CLOCK: [2026-10-20 Tue 00:00]--[2026-10-20 Tue 23:00] => 23:00",
    ":END:",
    "#+end_src",
    "* Project [hh:mm]", -- Duplicate titles must have independent totals.
    "** TODO Across midnight [hh:mm]",
    ":LOGBOOK:",
    "CLOCK: [2026-10-18 Sun 23:00]--[2026-10-20 Tue 01:15] => 26:15",
    ":END:",
    "* Empty [hh:mm]",
    "No clocks.",
})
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
local original_time = os.time
local now = original_time({ year = 2026, month = 10, day = 21, hour = 10, min = 30, sec = 0 })
-- selene: allow(incorrect_standard_library_use)
os.time = function(date)
    return date and original_time(date) or now
end

local ns = vim.api.nvim_create_namespace("orgmode.clock_totals")
local function marks(buf)
    return vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
end

local function totals(buf)
    return vim.tbl_map(function(mark)
        local line = vim.api.nvim_buf_get_lines(buf, mark[2], mark[2] + 1, false)[1]
        return "⏱ " .. line:sub(mark[3] + 2, mark[4].end_col - 1)
    end, marks(buf))
end

local function expect(buf, values)
    assert(
        vim.wait(5000, function()
            return vim.deep_equal(totals(buf), values)
        end, 10),
        vim.inspect({ actual = totals(buf), expected = values, messages = messages })
    )
end

local function open(path)
    vim.cmd.edit(vim.fn.fnameescape(path))

    return vim.api.nvim_get_current_buf()
end

local function timer()
    local result
    vim.uv.walk(function(handle)
        if not handle:is_closing() and handle.get_repeat and handle:get_repeat() == 60000 then
            result = handle
        end
    end)
    return result
end

local buf = open(main)
local summary = require("orgsidian.clock_totals")
expect(buf, { "⏱ 4:30", "⏱ 3:15", "⏱ 0:45", "⏱ 0:15", "⏱ 0:30", "⏱ 26:15", "⏱ 26:15", "⏱ 0:00" })
-- Let FileType/BufRead initialization finish before measuring cached ticks.
vim.wait(200, function()
    return false
end, 10)
summary.refresh(buf)
assert(#marks(buf) == 8 and marks(buf)[1][2] == 1)
assert(marks(buf)[1][4].virt_text[1][2] == "OrgClockTotalActive")
assert(marks(buf)[5][4].virt_text[1][2] == "OrgClockTotalActive")
assert(marks(buf)[2][4].virt_text[1][2] == "OrgClockTotal")
assert(vim.bo[buf].modified, "Time cookies are written to the unsaved buffer")
local initial_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
local cursor = vim.api.nvim_win_get_cursor(0)
local function without_values(lines)
    return vim.tbl_map(function(line)
        return (line:gsub("%[%d+:[0-5]%d%]", "[hh:mm]"))
    end, lines)
end

-- Exercise the real minute callback without waiting a full minute. An elapsed
-- update must reuse the snapshot, preserve all other source text and count once
-- when the same buffer is displayed in several splits.
local File = require("orgmode.files.file")
local new, parses = File.new, 0
File.new = function(...)
    if debug.getinfo(2, "S").source:find("orgsidian/clock_totals.lua", 1, true) then
        parses = parses + 1
    end
    return new(...)
end

local running = assert(timer(), "Visible active clocks need a minute timer")
now = now + 60
running:set_repeat(1)
running:again()
expect(buf, { "⏱ 4:31", "⏱ 3:15", "⏱ 0:45", "⏱ 0:15", "⏱ 0:31", "⏱ 26:15", "⏱ 26:15", "⏱ 0:00" })
running:set_repeat(60000)
running:again()
assert(parses == 0, "Minute ticks must not reparse or index the vault")
File.new = new
assert(vim.deep_equal(without_values(initial_lines), without_values(vim.api.nvim_buf_get_lines(buf, 0, -1, false))))
assert(vim.deep_equal(cursor, vim.api.nvim_win_get_cursor(0)))
assert(vim.bo[buf].modified and vim.fn.readfile(main)[2] == "* Project [hh:mm]")
vim.cmd("vsplit")
summary.refresh(buf)
assert(#marks(buf) == 8)
vim.cmd.close()

-- Unsaved date edits update totals, without rewriting CLOCK suffixes on disk.
vim.api.nvim_buf_set_lines(buf, 7, 8, false, {
    "CLOCK: [2026-10-20 Tue 10:00]--[2026-10-20 Tue 12:00] => 1:00",
})
expect(buf, { "⏱ 5:31", "⏱ 4:15", "⏱ 0:45", "⏱ 0:15", "⏱ 0:31", "⏱ 26:15", "⏱ 26:15", "⏱ 0:00" })
assert(vim.fn.readfile(main)[8] == initial_lines[8])

-- Moving a whole nested task to another H1 transfers its duration exactly once.
local moved = vim.api.nvim_buf_get_lines(buf, 10, 14, false)
vim.api.nvim_buf_set_lines(buf, 10, 14, false, {})
local empty_row
for row, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if line:match("^%* Empty ") then
        empty_row = row - 1
    end
end

vim.api.nvim_buf_set_lines(buf, empty_row, empty_row, false, moved)
expect(buf, { "⏱ 4:46", "⏱ 3:30", "⏱ 0:15", "⏱ 0:31", "⏱ 27:00", "⏱ 27:00", "⏱ 0:45", "⏱ 0:00" })

-- Hidden loaded buffers still receive edits; the minute timer is needed only
-- while an active clock is visible, and restarts when its file is shown again.
vim.cmd.enew()
vim.bo.filetype = "text"
assert(vim.wait(2000, function()
    return timer() == nil
end, 10))
vim.api.nvim_buf_set_lines(buf, 2, 5, false, {}) -- Remove the H1's own 30 minutes.
expect(buf, { "⏱ 4:16", "⏱ 3:30", "⏱ 0:15", "⏱ 0:31", "⏱ 27:00", "⏱ 27:00", "⏱ 0:45", "⏱ 0:00" })
assert(timer() == nil)
open(main)
assert(vim.wait(2000, function()
    return timer() ~= nil
end, 10))

-- Keep Orgsidian annotations independent, including its end-of-line mode.
vim.cmd("Orgsidian annotations off")
expect(buf, { "⏱ 4:16", "⏱ 3:30", "⏱ 0:15", "⏱ 0:31", "⏱ 27:00", "⏱ 27:00", "⏱ 0:45", "⏱ 0:00" })

-- The requested 5.5-hour tree: own logs plus nested totals, multiple sessions
-- on one task, and a skipped heading level. H1 is not required for a total.
local example = write("Recursive.org", {
    "* Project [hh:mm]",
    "** First branch [hh:mm]",
    "**** First leaf [hh:mm]",
    ":LOGBOOK:",
    "CLOCK: [2026-10-20 Tue 08:00]--[2026-10-20 Tue 09:00] => 1:00",
    ":END:",
    "** Second branch [hh:mm]",
    ":LOGBOOK:",
    "CLOCK: [2026-10-20 Tue 09:00]--[2026-10-20 Tue 10:30] => 1:30",
    ":END:",
    "*** Second leaf [hh:mm]",
    ":LOGBOOK:",
    "CLOCK: [2026-10-20 Tue 11:00]--[2026-10-20 Tue 12:00] => 1:00",
    "CLOCK: [2026-10-20 Tue 13:00]--[2026-10-20 Tue 15:00] => 2:00",
    ":END:",
})
local example_buf = open(example)
expect(example_buf, { "⏱ 5:30", "⏱ 1:00", "⏱ 1:00", "⏱ 4:30", "⏱ 3:00" })
vim.api.nvim_buf_set_lines(example_buf, 0, 1, false, {})
expect(example_buf, { "⏱ 1:00", "⏱ 1:00", "⏱ 4:30", "⏱ 3:00" })

-- Real native clock in/out/cancel updates the summary from buffer changes.
local vault = vim.fs.joinpath(root, "vault")
vim.fn.mkdir(vim.fs.joinpath(vault, ".obsidian"), "p")
local clock_path = vim.fs.joinpath(vault, "Clock.org")
vim.fn.writefile({ "* Work [hh:mm]", "** TODO Native clock [hh:mm]" }, clock_path)
local clock_buf = open(clock_path)
expect(clock_buf, { "⏱ 0:00", "⏱ 0:00" })
local org = require("orgmode").instance()
org.clock.clocked_headline = nil
vim.api.nvim_win_set_cursor(0, { 2, 0 })
org.clock:org_clock_in():wait()
expect(clock_buf, { "⏱ 0:00", "⏱ 0:00" })
assert(vim.wait(2000, function()
    return marks(clock_buf)[1][4].virt_text[1][2] == "OrgClockTotalActive"
end, 10))
now = now + 65 * 60
summary.refresh(clock_buf)
expect(clock_buf, { "⏱ 1:05", "⏱ 1:05" })
org.clock:org_clock_out()
expect(clock_buf, { "⏱ 1:05", "⏱ 1:05" })
assert(vim.wait(2000, function()
    return marks(clock_buf)[1][4].virt_text[1][2] == "OrgClockTotal"
end, 10))
org.clock:org_clock_in():wait()
now = now + 5 * 60
summary.refresh(clock_buf)
expect(clock_buf, { "⏱ 1:10", "⏱ 1:10" })
org.clock:org_clock_cancel()
expect(clock_buf, { "⏱ 1:05", "⏱ 1:05" })
assert(vim.deep_equal(vim.fn.readfile(clock_path), { "* Work [hh:mm]", "** TODO Native clock [hh:mm]" }))

-- Only normal Org buffers participate, and changing filetype removes the marks.
vim.bo[clock_buf].filetype = "text"
assert(vim.wait(2000, function()
    return #marks(clock_buf) == 0
end, 10))
vim.bo[clock_buf].filetype = "org"
expect(clock_buf, { "⏱ 1:05", "⏱ 1:05" })
summary.setup() -- Repeated setup must not duplicate buffer callbacks or timers.
assert(#marks(clock_buf) == 2)
vim.cmd("%bwipeout!")
assert(timer() == nil)
-- selene: allow(incorrect_standard_library_use)
os.time = original_time
for _, client in ipairs(vim.lsp.get_clients()) do
    client:stop(true)
end

for _, message in ipairs(messages) do
    assert(message[2] ~= vim.log.levels.ERROR, tostring(message[1]))
end

vim.cmd.cd(vim.fn.fnameescape(plugin_dir))
assert(vim.uv.fs_realpath(root) and vim.fs.basename(root) ~= "")
vim.fn.delete(root, "rf")
print("Org recursive clock totals, native clock lifecycle, live edits and cached minute updates passed")
