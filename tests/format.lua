-- nvim --headless -u NONE -i NONE -l tests/format.lua
local plugin_dir = assert(vim.uv.cwd())
vim.opt.rtp:prepend(plugin_dir)
vim.opt.swapfile, vim.opt.hidden, vim.opt.loadplugins = false, true, true
vim.g.mapleader = " "
vim.cmd("filetype plugin on")
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
local path = vim.fs.joinpath(root, "Format.org")
local planning = "  SCHEDULED: <2026-10-11 Sun> DEADLINE: <2026-10-17 Sat> CLOSED: [2026-10-21 Wed 10:32]"
local prose = "A long paragraph must remain exactly as written. "
    .. string.rep("Do not wrap Org structure or prose. ", 5)
local source = {
    "#+title: Formatting regression",
    "* DONE Project",
    planning,
    "",
    "** DONE Camera :project-t5:работа:",
    "   DEADLINE: <2026-10-18> CLOSED: [2026-10-18 Sun 10:49]",
    "   :LOGBOOK:",
    "   CLOCK: [2026-10-17 Sat 11:40]--[2026-10-17 Sat 15:25] => 0:00",
    "   CLOCK: [2026-10-16 Fri 22:10]--[2026-10-17 Sat 01:48] => 3:38",
    "   CLOCK: [2026-10-15 Thu 12:53]--[2026-10-15 Thu 15:05] => 2:12",
    "   :END:",
    "",
    "** DOING " .. string.rep("Длинный заголовок ", 7) .. ":project-t5:",
    "   :PROPERTIES:",
    "   :ID: stable-id",
    "   :END:",
    "",
    prose,
    "Second prose line must remain separate.",
    "- [ ] A list item with a long description and enough words to exceed the textwidth setting.",
    "",
    "  | Name | Hours |",
    "  | a | 1 |",
    "  | Longer | 20 |",
    "",
    "#+begin_src org",
    "* Example :leave-unchanged:",
    "CLOCK: [2026-10-20 Tue 10:00]--[2026-10-20 Tue 12:00] => 0:00",
    "|do|not|format|",
    "#+end_src",
}
vim.fn.writefile(source, path)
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
vim.cmd.edit(vim.fn.fnameescape(path))
assert(vim.bo.formatexpr:find("orgsidian.formatter", 1, true))
vim.bo.textwidth = 20
vim.wo.foldmethod, vim.wo.foldenable = "manual", true
vim.cmd("6,11fold")
vim.api.nvim_win_set_cursor(0, { 3, 2 })
local view = vim.fn.winsaveview()
local folded = vim.fn.foldclosed(6)
local mapping = vim.fn.maparg("<leader>of", "n", false, true)
assert(mapping.callback)
mapping.callback()
local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
assert(#lines == #source, "Formatting must not split or join source lines")
assert(lines[3] == planning, "A long planning line must remain intact")
local prefix, tags = lines[5]:match("^(.-)(:project%-t5:работа:)$")
assert(tags and vim.fn.strdisplaywidth(prefix) == 79, lines[5])
assert(lines[13]:find(":project-t5:", 1, true), "Do not alter hyphens in tag identities")
assert(lines[8]:find("=> 3:45", 1, true), "Recalculate clock duration from timestamps")
for _, row in ipairs({ 1, 2, 3, 4, 6, 7, 9, 10, 11, 14, 15, 16, 17, 18, 19, 20, 26, 27, 28, 29, 30 }) do
    assert(lines[row] == source[row], "Unexpected change to source line " .. row)
end
assert(vim.fn.strdisplaywidth(lines[22]) == vim.fn.strdisplaywidth(lines[23]))
assert(vim.fn.strdisplaywidth(lines[23]) == vim.fn.strdisplaywidth(lines[24]))
assert(vim.deep_equal(view, vim.fn.winsaveview()) and vim.wo.foldenable and vim.fn.foldclosed(6) == folded)
local tick = vim.api.nvim_buf_get_changedtick(0)
mapping.callback()
assert(vim.api.nvim_buf_get_changedtick(0) == tick, "Formatting should be idempotent")

-- Exercise the actual gq operator repeatedly with closed folds and a narrow
-- textwidth. Even unhandled lines must not fall back to paragraph formatting.
vim.cmd("normal! gggqG")
vim.cmd("normal! gggqG")
assert(vim.deep_equal(lines, vim.api.nvim_buf_get_lines(0, 0, -1, false)))
local buf = vim.api.nvim_get_current_buf()
require("orgsidian.clock_totals").refresh(buf)
local clock_ns = vim.api.nvim_get_namespaces()["orgmode.clock_totals"]
local totals = vim.api.nvim_buf_get_extmarks(buf, clock_ns, 0, -1, { details = true })
assert(#totals == 0, "Headings without time cookies must not show totals")

-- A selected heading formats independently; clocks outside the range remain
-- untouched. Native insert-mode textwidth handling must not wrap a timestamp.
vim.api.nvim_buf_set_lines(buf, 7, 8, false, { source[8] })
require("orgsidian.formatter").range(5, 5)
assert(vim.api.nvim_buf_get_lines(buf, 7, 8, false)[1] == source[8])
vim.cmd("normal! gg")
vim.api.nvim_feedkeys(
    vim.api.nvim_replace_termcodes("OSCHEDULED: <2026-10-21 Wed> DEADLINE: <2026-10-30 Fri><Esc>", true, false, true),
    "nx",
    false
)
assert(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "SCHEDULED: <2026-10-21 Wed> DEADLINE: <2026-10-30 Fri>")
assert(vim.deep_equal(vim.fn.readfile(path), source), "Formatting must not save the document")
for _, message in ipairs(messages) do
    assert(message[2] ~= vim.log.levels.ERROR, tostring(message[1]))
end

vim.cmd("%bwipeout!")
assert(vim.uv.fs_realpath(root) and vim.fs.basename(root) ~= "")
vim.fn.delete(root, "rf")
print("Org structural formatting preserves planning, tags, clocks, prose and folds without gq fallback")
