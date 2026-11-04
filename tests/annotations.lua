-- nvim --headless -u NONE -i NONE -l tests/annotations.lua
local plugin_dir = assert(vim.uv.cwd())
vim.opt.rtp:prepend(plugin_dir)
vim.opt.swapfile, vim.opt.hidden, vim.opt.loadplugins = false, true, true
vim.g.mapleader = " "
vim.cmd("filetype plugin on")
local root = vim.fn.tempname()
local vault = vim.fs.joinpath(root, "vault")
vim.fn.mkdir(vim.fs.joinpath(vault, ".obsidian"), "p")
local function write(name, lines)
    local path = vim.fs.joinpath(vault, name)
    vim.fn.writefile(lines, path)

    return path
end

local main = write("Main.md", {
    "---",
    "title: Main",
    "---",
    "",
    "# Main",
    "",
    "## Section",
    "Paragraph ^anchor",
    "",
    "## Parent",
    "",
    "### Child",
    "[Reverse](id:reverse)",
    "",
    "# Second H1",
    "",
})
local no_h1 = write("No H1.md", { "---", "title: Without H1", "---", "", "Body" })
local plain = write("Plain.md", { "Body" })
local yaml_only = write("YAML.md", { "---", "title: YAML only", "---" })
local empty = write("Empty.md", { "" })
local multi = write("Multi.md", { "# First", "Text", "# Second", "Text" })
local setext = write("Setext.md", { "Title", "=====", "", "Section", "-------", "Text" })
local duplicate = write("Duplicate.md", { "# Root", "## Same", "First", "## Same", "Second" })
local detailed = write("Detailed.md", { "# Detailed", "", "## Transport" })
local setext_eof = write("Setext EOF.md", { "Title", "=====" })
local long_title =
    "Реализовать транспорт соединений и диагностику повторного подключения сервера LSP"
write("Detailed tasks.org", {
    "* FoxSense",
    "** DOING [#A] " .. long_title,
    "SCHEDULED: <2026-10-20 Tue> DEADLINE: <2026-10-23 Fri>",
    "[[file:Detailed.md::#Transport][Transport]]",
    "[[file:Setext EOF.md][Setext EOF]]",
})
write("Other.md", { "# Other", "[[Main#Section]]" })
local tasks = write("Tasks.org", {
    "* Project",
    "** DOING [#A] Whole",
    ":PROPERTIES:",
    ":ID: whole",
    ":END:",
    "[[file:Main.md][Whole file]]",
    "** TODO Section task",
    "[[file:Main.md::#Section][Section]]",
    "[[file:Main.md::#Section][Again]]",
    "[[file:Main.md::#^anchor][Block]]",
    "** BLOCKED Child task",
    "[[file:Main.md::#Child][Child]]",
    "** TODO Reverse",
    ":PROPERTIES:",
    ":ID: reverse",
    ":END:",
    "** TODO First heading",
    "[[file:Main.md::#Main][Main]]",
    "** DONE File contexts",
    "[[file:No H1.md][No H1]]",
    "[[file:Plain.md][Plain]]",
    "[[file:YAML.md][YAML]]",
    "[[file:Empty.md][Empty]]",
    "[[file:Multi.md][Multi]]",
    "[[file:Setext.md][Setext]]",
    "** TODO Missing",
    "[[file:Missing.md][Missing]]",
    "[[file:Duplicate.md::#Same][Ambiguous]]",
    "** TODO Cross",
    "[[id:whole][Another task]]",
    "** TODO Extra one",
    "[[file:Main.md::#Section][Section]]",
    "** TODO Extra two",
    "[[file:Main.md::#Section][Section]]",
    "** TODO Setext section",
    "[[file:Setext.md::#Section][Section]]",
    "** TODO Unlinked",
    "#+begin_src org",
    "[[file:Plain.md][Not a relationship]]",
    "#+end_src",
})
local messages = {}
vim.notify = function(message, level)
    messages[#messages + 1] = { tostring(message), level }
end
dofile(vim.fs.joinpath(plugin_dir, "tests/helpers/native.lua")).setup({
    plugin_dir = plugin_dir,
    runtime = root,
    vaults = { vault },
})
local index = require("orgsidian.index")
local ns = vim.api.nvim_get_namespaces()["orgsidian.annotations"]
local footer_ns = vim.api.nvim_get_namespaces()["orgsidian.footer"]
local function open(path)
    vim.cmd.edit(vim.fn.fnameescape(path))

    return vim.api.nvim_get_current_buf()
end

local function wait_for(predicate)
    assert(vim.wait(5000, predicate, 10), vim.inspect(messages))
end

local function marks(buf)
    return vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
end

local function at(buf, row)
    for _, mark in ipairs(marks(buf)) do
        if mark[2] == row then
            return mark[4]
        end
    end
    error("No annotation at row " .. row .. ": " .. vim.inspect(marks(buf)))
end

local function text(mark)
    local parts = {}
    for _, line in ipairs(mark.virt_lines or { mark.virt_text }) do
        for _, chunk in ipairs(line) do
            parts[#parts + 1] = chunk[1]
        end
    end
    return table.concat(parts)
end

local function ready(path)
    local buf = open(path)
    wait_for(function()
        return vim.b[buf].orgsidian_annotations_ready
    end)
    return buf
end

local main_buf = ready(main)
wait_for(function()
    return #marks(main_buf) == 3
end)
assert(not vim.bo[main_buf].modified)
assert(#vim.api.nvim_buf_get_lines(main_buf, 0, -1, false) == 16)
local first = at(main_buf, 4)
assert(#first.virt_lines == 2, "File and H1 links must retain separate scopes")
assert(text(first):find("File: DOING Whole", 1, true) and text(first):find("First heading", 1, true))
assert(text(at(main_buf, 6)):find("+2", 1, true)) -- Three tasks and another Markdown document.
assert(text(at(main_buf, 11)):find("Child task", 1, true) and text(at(main_buf, 11)):find("Reverse", 1, true))
for _, mark in ipairs(marks(main_buf)) do
    assert(mark[2] ~= 9 and mark[2] ~= 14, "Do not inherit links to parent/other H1 headings")
end

local graph = assert(index.get(vault))
local groups = require("orgsidian.context").scopes(graph, main)
assert(groups[1].scope.kind == "file" and #groups[1].tasks == 1)
for _, group in ipairs(groups) do
    if group.scope.title == "Section" then
        assert(#group.tasks == 3 and #group.documents == 1, vim.inspect(group))
    end
end

-- File links use the first H1 once, or the start after YAML if there is no H1.
local no_h1_buf = ready(no_h1)
assert(at(no_h1_buf, 3).virt_lines_above)
local plain_buf = ready(plain)
assert(at(plain_buf, 0).virt_lines_above)
local yaml_buf = ready(yaml_only)
assert(not at(yaml_buf, 2).virt_lines_above)
local empty_buf = ready(empty)
assert(at(empty_buf, 0).virt_lines_above)
local multi_buf = ready(multi)
assert(#marks(multi_buf) == 1 and text(at(multi_buf, 0)):find("File contexts", 1, true))
local setext_buf = ready(setext)
assert(at(setext_buf, 2).virt_lines_above and at(setext_buf, 5).virt_lines_above)
local duplicate_buf = ready(duplicate)
assert(#marks(duplicate_buf) == 0, "Ambiguous links must not become confirmed annotations")

-- Detailed mode uses the same scopes and anchors, shows every object (not the
-- line preview limit), and keeps full titles, metadata and source locations.
vim.cmd("Orgsidian annotations block")
assert(#marks(main_buf) == 3)
local section = at(main_buf, 6)
assert(section.virt_lines and not section.virt_text)
assert(text(section):find("Related tasks · section", 1, true))
assert(text(section):find("Related documents · section", 1, true))
for _, title in ipairs({ "Section task", "Extra one", "Extra two", "Other.md # Other" }) do
    assert(text(section):find(title, 1, true), text(section))
end
assert(not text(section):find("+2", 1, true))
local long_token = string.rep("Ж界🙂", 20)
local unicode_lines = require("orgsidian.ui.annotation_block").lines({
    scope = { kind = "heading" },
    tasks = { { object = { state = "TODO", title = long_token, path = tasks, row = 1 } } },
    documents = {},
    objects = {},
}, vault, 24, 4)
assert(text({ virt_lines = unicode_lines }):gsub("%s", ""):find(long_token, 1, true))
for _, line in ipairs(unicode_lines) do
    local parts = {}
    for _, chunk in ipairs(line) do
        parts[#parts + 1] = chunk[1]
    end
    assert(vim.fn.strdisplaywidth(table.concat(parts)) <= 24, "Wide characters must fit the text area")
end
assert(text(at(main_buf, 4)):find("Related tasks · file", 1, true))
assert(text(at(main_buf, 4)):find("Priority A", 1, true))
assert(text(at(main_buf, 4)):find("Tasks.org:2", 1, true))
assert(at(no_h1_buf, 3).virt_lines_above and at(empty_buf, 0).virt_lines_above)
assert(at(setext_buf, 2).virt_lines_above and at(setext_buf, 5).virt_lines_above)
local detailed_buf = ready(detailed)
local detail = at(detailed_buf, 2)
for _, value in ipairs({ "FoxSense", "Priority A", "Scheduled: 2026-10-20", "Deadline: 2026-10-23" }) do
    assert(text(detail):find(value, 1, true), text(detail))
end

local joined = text(detail):gsub("%s+", " ")
assert(joined:find(long_title, 1, true), joined)
local eof_buf = ready(setext_eof)
assert(at(eof_buf, 2).virt_lines_above, "Concealed Setext at EOF must keep its block visible")
vim.cmd("Orgsidian annotations below")

-- Org shows Markdown relations at their task; explicit Org-to-Org links work
-- within the same file. Its own unlinked tasks do not create virtual content.
local org_buf = ready(tasks)
assert(text(at(org_buf, 1)):find("Cross", 1, true) and text(at(org_buf, 1)):find("Main.md", 1, true))
assert(text(at(org_buf, 12)):find("Main.md # Child", 1, true))
for _, mark in ipairs(marks(org_buf)) do
    assert(not text(mark[4]):find("Unlinked", 1, true))
end

-- Native panel actions update scoped annotations using the shared snapshot.
open(main)
vim.cmd("Orgsidian annotations block")
vim.cmd("Orgsidian panel float")
local panel = vim.api.nvim_get_current_buf()
wait_for(function()
    return vim.b[panel].orgsidian_ready
end)
local selected
for row, line in ipairs(vim.api.nvim_buf_get_lines(panel, 0, -1, false)) do
    if line:find("DOING [#A]  Whole", 1, true) then
        selected = row
        break
    end
end
assert(selected)
vim.api.nvim_win_set_cursor(0, { selected, 0 })
vim.fn.maparg("t", "n", false, true).callback()
wait_for(function()
    return text(at(main_buf, 4)):find("BLOCKED Whole", 1, true)
end)
assert(vim.fn.readfile(tasks)[2] == "** DOING [#A] Whole")
vim.fn.maparg("q", "n", false, true).callback()
assert(at(main_buf, 4).virt_lines and text(at(main_buf, 4)):find("Priority A", 1, true))

-- Position, enable/disable and insert-mode transitions only redraw; they never
-- index, modify source text, create a buffer/window or consume cursor lines.
open(setext)
local scan, calls = index.scan, 0
index.scan = function(...)
    calls = calls + 1
    return scan(...)
end

local cursor, windows = vim.api.nvim_win_get_cursor(0), #vim.api.nvim_list_wins()
vim.cmd("Orgsidian annotations after")
assert(at(setext_buf, 0).virt_text_pos == "eol" and at(setext_buf, 3).virt_text_pos == "eol")
assert(vim.deep_equal(cursor, vim.api.nvim_win_get_cursor(0)))
vim.cmd("Orgsidian annotations off")
assert(#marks(main_buf) == 0 and #marks(setext_buf) == 0)
assert(#vim.api.nvim_buf_get_extmarks(setext_buf, footer_ns, 0, -1, {}) == 1)
vim.cmd("Orgsidian annotations line")
assert(at(setext_buf, 0).virt_text)
vim.cmd("Orgsidian annotations block")
assert(at(setext_buf, 2).virt_lines and not at(setext_buf, 2).virt_text)
vim.cmd("Orgsidian annotations off")
assert(#marks(setext_buf) == 0)
vim.cmd("Orgsidian annotations line")
assert(at(setext_buf, 0).virt_text, "Block/off must preserve the last line position")
vim.cmd("Orgsidian annotations block")
vim.api.nvim_exec_autocmds("InsertEnter", { buffer = setext_buf })
assert(#marks(setext_buf) == 0 and #marks(main_buf) > 0)
vim.api.nvim_exec_autocmds("InsertLeave", { buffer = setext_buf })
assert(at(setext_buf, 2).virt_lines)

-- Reflow to the narrowest split is cached-only and must retain full Unicode
-- titles, state highlights and all metadata. Closing the split expands again.
open(detailed)
vim.cmd("vsplit")
local narrow = vim.api.nvim_get_current_win()
vim.api.nvim_win_set_width(narrow, 38)
vim.api.nvim_exec_autocmds("WinResized", {})
wait_for(function()
    for _, line in ipairs(at(detailed_buf, 2).virt_lines) do
        local parts = {}
        for _, chunk in ipairs(line) do
            parts[#parts + 1] = chunk[1]
        end
        if vim.fn.strdisplaywidth(table.concat(parts)) > 38 then
            return false
        end
    end
    return true
end)
local wrapped = at(detailed_buf, 2)
assert(text(wrapped):gsub("%s+", " "):find(long_title, 1, true), text(wrapped))
local colored = false
for _, line in ipairs(wrapped.virt_lines) do
    for _, chunk in ipairs(line) do
        colored = colored or chunk[2] == "@org.keyword.face.DOING"
    end
end
assert(colored)
local wrapped_count = #wrapped.virt_lines
vim.api.nvim_win_close(narrow, true)
wait_for(function()
    return #at(detailed_buf, 2).virt_lines < wrapped_count
end)
assert(not vim.bo[detailed_buf].modified and #vim.api.nvim_buf_get_lines(detailed_buf, 0, -1, false) == 3)
open(setext)
vim.cmd("Orgsidian annotations below")
assert(at(setext_buf, 2).virt_lines)
vim.api.nvim_exec_autocmds("InsertEnter", { buffer = setext_buf })
assert(#marks(setext_buf) == 0 and #marks(main_buf) > 0)
vim.api.nvim_exec_autocmds("InsertLeave", { buffer = setext_buf })
assert(#marks(setext_buf) == 2)
assert(calls == 0 and #vim.api.nvim_list_wins() == windows)
index.scan = scan

-- A source edit moves the scope to the new live heading, rather than leaving
-- the annotation on the old row. The first scope remains below YAML/H1.
open(main)
vim.api.nvim_buf_set_lines(main_buf, 6, 6, false, { "", "New paragraph", "" })
vim.api.nvim_exec_autocmds("TextChanged", { buffer = main_buf })
wait_for(function()
    for _, mark in ipairs(marks(main_buf)) do
        if mark[2] == 9 then
            return true
        end
    end

    return false
end)
assert(text(at(main_buf, 9)):find("Section task", 1, true))

-- A normal buffer becoming an outside document loses both virtual views.
local outside = vim.fs.joinpath(root, "Outside.md")
vim.api.nvim_buf_set_name(main_buf, outside)
vim.api.nvim_exec_autocmds("BufFilePost", { buffer = main_buf })
wait_for(function()
    return #marks(main_buf) == 0
end)
assert(#vim.api.nvim_buf_get_extmarks(main_buf, footer_ns, 0, -1, {}) == 0)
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
print("Orgsidian scoped virtual lines/blocks, reflow and native integration tests passed")
