-- nvim --headless -u NONE -i NONE -l tests/footer.lua
local plugin_dir = assert(vim.uv.cwd())
vim.opt.rtp:prepend(plugin_dir)
vim.opt.swapfile = false
vim.opt.hidden = true
vim.opt.loadplugins = true
vim.g.mapleader = " "
vim.cmd("filetype plugin on")
local root = vim.fn.tempname()
local first, second = vim.fs.joinpath(root, "first"), vim.fs.joinpath(root, "second")
for _, path in ipairs({ first, second, vim.fs.joinpath(first, "nested") }) do
    vim.fn.mkdir(vim.fs.joinpath(path, ".obsidian"), "p")
end

local function write(vault, name, lines)
    local path = vim.fs.joinpath(vault, name)
    vim.fn.writefile(lines, path)

    return path
end

local note = write(first, "Note.md", { "# Note", "", "## Section", "Paragraph ^block" })
local org = write(first, "Tasks.org", {
    "* Project",
    "** TODO First",
    "[[file:Note.md::#Section][Section]]",
    "[[file:Note.md::#Section][Repeated]]",
    "[[file:Note.md::#^block][Block]]",
    "** DOING Second",
    "[[file:Note.md][Whole file]]",
    "** DONE Third",
    "[[file:Note.md::#Section][Section]]",
    "** BLOCKED Unlinked",
    "[[file:Missing.md][Missing]]",
})
local links = write(first, "Links.md", { "# Links", "[[Note#Section]]" })
local empty = write(first, "Empty.md", { "" })
write(vim.fs.joinpath(first, "nested"), "Hidden.org", { "* TODO Hidden", "[[file:../Note.md][Not a relation]]" })
local other = write(second, "Note.md", { "# Other" })
write(second, "Tasks.org", { "* CANCELLED Other task", "[[file:Note.md][Other]]" })
local messages = {}
vim.notify = function(message, level)
    messages[#messages + 1] = { tostring(message), level }
end
dofile(vim.fs.joinpath(plugin_dir, "tests/helpers/native.lua")).setup({
    plugin_dir = plugin_dir,
    runtime = root,
    vaults = { first, second },
})
local index = require("orgsidian.index")
local ns = vim.api.nvim_get_namespaces()["orgsidian.footer"]
local function open(path)
    vim.cmd.edit(vim.fn.fnameescape(path))

    return vim.api.nvim_get_current_buf()
end

local function wait_for(predicate)
    assert(vim.wait(5000, predicate, 10), vim.inspect(messages))
end

local function summary(buf, predicate)
    wait_for(function()
        return vim.b[buf].orgsidian_footer_ready
            and vim.b[buf].orgsidian_summary
            and predicate(vim.b[buf].orgsidian_summary)
    end)
end

local function changed(buf)
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })
end

local function mark(buf)
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    assert(#marks == 1, vim.inspect(marks))
    assert(marks[1][2] == vim.api.nvim_buf_line_count(buf) and marks[1][4].virt_lines_above)
    return marks[1][4]
end

local note_buf = open(note)
summary(note_buf, function(s)
    return s.tasks == 3
        and s.states.TODO == 1
        and s.states.DOING == 1
        and s.states.DONE == 1
        and s.documents == 2
        and s.issues == 0
end)
assert(not vim.bo[note_buf].modified)
assert(mark(note_buf).virt_lines[2][1][1] == "Orgsidian")
local native_ns = vim.api.nvim_get_namespaces()["obsidian.footer"]
wait_for(function()
    return native_ns and #vim.api.nvim_buf_get_extmarks(note_buf, native_ns, 0, -1, {}) == 1
end)
local native_mark = vim.api.nvim_buf_get_extmarks(note_buf, native_ns, 0, -1, { details = true })[1][4]
assert(mark(note_buf).virt_lines[1][1][1] == native_mark.virt_lines[1][1][1])
assert(#vim.api.nvim_list_wins() == 1, "Footer must work without a panel")
assert(#vim.api.nvim_buf_get_lines(note_buf, 0, -1, false) == 4, "Footer must stay virtual")
local state_chunks = mark(note_buf).virt_lines[3]
assert(state_chunks[1][1] == "TODO 1" and state_chunks[1][2] == "@org.keyword.todo")
local org_buf = open(org)
summary(org_buf, function(s)
    return s.tasks == 4 and s.states.BLOCKED == 1 and s.documents == 1 and s.issues == 1
end)
local before = vim.deepcopy(vim.b[org_buf].orgsidian_summary)
vim.api.nvim_win_set_cursor(0, { 8, 0 })
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = org_buf })
vim.wait(300, function()
    return false
end, 10)
assert(vim.deep_equal(before, vim.b[org_buf].orgsidian_summary), "Org totals must not depend on the current task")
assert(not vim.bo[org_buf].modified)

-- A hidden modified Org buffer updates all attached file footers, even when
-- its changes have not reached disk. Duplicate section/block links count once.
open(note)
vim.api.nvim_buf_set_lines(org_buf, 1, 2, false, { "** DOING First" })
changed(org_buf)
summary(note_buf, function(s)
    return s.tasks == 3 and s.states.DOING == 2 and s.states.TODO == nil
end)
summary(org_buf, function(s)
    return s.tasks == 4 and s.states.DOING == 2
end)
assert(vim.fn.readfile(org)[2] == "** TODO First")

-- Shared snapshots deliver every callback and notify the panel as well.
local received = {}
index.scan(first, function(graph, err)
    assert(graph, err)
    received[1] = graph
end)
index.scan(first, function(graph, err)
    assert(graph, err)
    received[2] = graph
end)
wait_for(function()
    return received[1] and received[2]
end)
assert(received[1] == received[2])
vim.cmd("Orgsidian panel split")
local panel = vim.api.nvim_get_current_buf()
local panel_win = vim.api.nvim_get_current_win()
wait_for(function()
    return vim.b[panel].orgsidian_ready
end)
assert(#vim.api.nvim_buf_get_extmarks(panel, ns, 0, -1, {}) == 0)
vim.api.nvim_buf_set_lines(org_buf, 5, 6, false, { "** CANCELLED Second" })
-- Request through the shared index only; both panel and footer must update.
index.scan(first)
summary(note_buf, function(s)
    return s.states.CANCELLED == 1 and s.states.DOING == 1
end)
wait_for(function()
    return table.concat(vim.api.nvim_buf_get_lines(panel, 0, -1, false), "\n"):find("CANCELLED  Second", 1, true)
end)

-- Rendering or navigating the focused panel cannot invalidate either view.
local scan, calls = index.scan, 0
index.scan = function(...)
    calls = calls + 1
    return scan(...)
end
changed(panel)
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = panel })
vim.wait(600, function()
    return false
end, 10)
assert(calls == 0)
index.scan = scan
vim.fn.maparg("q", "n", false, true).callback()
assert(not vim.api.nvim_win_is_valid(panel_win))

-- Reanchor after appending text; empty files and several visible vaults work.
vim.api.nvim_buf_set_lines(note_buf, -1, -1, false, { "", "Appended text" })
changed(note_buf)
summary(note_buf, function(s)
    return s.tasks == 3
end)
vim.wait(400, function()
    return false
end, 10)
mark(note_buf)
local empty_buf = open(empty)
summary(empty_buf, function(s)
    return s.tasks == 0 and s.documents == 0 and s.issues == 0
end)
assert(#mark(empty_buf).virt_lines == 2)
vim.cmd("vsplit")
local other_buf = open(other)
summary(other_buf, function(s)
    return s.tasks == 1 and s.states.CANCELLED == 1
end)
assert(vim.b[note_buf].orgsidian_summary.tasks == 3)

-- File totals include links anywhere in Org and both directions, while a
-- standalone document or a metadata/tool buffer does not acquire a footer.
local link_buf = open(links)
summary(link_buf, function(s)
    return s.tasks == 0 and s.documents == 1
end)
local outside = open(write(root, "Outside.md", { "# Outside" }))
vim.wait(300, function()
    return false
end, 10)
assert(#vim.api.nvim_buf_get_extmarks(outside, ns, 0, -1, {}) == 0)
local tool = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(tool, "orgsidian-test://Note.md")
vim.bo[tool].filetype = "markdown"
vim.api.nvim_set_current_buf(tool)
vim.wait(300, function()
    return false
end, 10)
assert(#vim.api.nvim_buf_get_extmarks(tool, ns, 0, -1, {}) == 0)

-- Moving an attached buffer outside its vault removes stale virtual text.
open(empty)
vim.api.nvim_buf_set_name(empty_buf, vim.fs.joinpath(root, "Moved.md"))
vim.api.nvim_exec_autocmds("BufFilePost", { buffer = empty_buf })
wait_for(function()
    return vim.b[empty_buf].orgsidian_summary == nil
end)
assert(#vim.api.nvim_buf_get_extmarks(empty_buf, ns, 0, -1, {}) == 0)

-- Reopening the last closed buffer in a vault rechecks external disk edits,
-- rather than keeping an indefinitely old cached snapshot.
vim.api.nvim_buf_delete(other_buf, { force = true })
write(second, "Tasks.org", { "* TODO Changed outside", "[[file:Note.md][Other]]" })
other_buf = open(other)
summary(other_buf, function(s)
    return s.tasks == 1 and s.states.TODO == 1 and s.states.CANCELLED == nil
end)
for _, message in ipairs(messages) do
    assert(message[2] ~= vim.log.levels.ERROR, message[1])
end

for _, client in ipairs(vim.lsp.get_clients()) do
    client:stop(true)
end

vim.cmd("%bwipeout!")
vim.cmd.cd(vim.fn.fnameescape(plugin_dir))
assert(vim.uv.fs_realpath(root) and vim.fs.basename(root) ~= "")
vim.fn.delete(root, "rf")
print("Orgsidian whole-file footer, shared index and panel integration tests passed")
