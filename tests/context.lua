-- nvim --headless -u NONE -i NONE -l tests/context.lua
local plugin_dir = assert(vim.uv.cwd())
vim.opt.rtp:prepend(plugin_dir)
vim.opt.swapfile = false
vim.opt.shadafile = "NONE"
vim.opt.loadplugins = true
vim.opt.hidden = true
vim.g.mapleader = " "
vim.cmd("filetype plugin on")
local root = vim.fn.tempname()
local first, second = vim.fs.joinpath(root, "first"), vim.fs.joinpath(root, "second")
local nested = vim.fs.joinpath(first, "nested")
for _, path in ipairs({ first, second, nested }) do
    vim.fn.mkdir(vim.fs.joinpath(path, ".obsidian"), "p")
end

local function write(relative, lines, vault)
    local path = vim.fs.joinpath(vault or first, relative)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(lines, path)

    return path
end

local transport = write("Transport.md", {
    "---",
    "aliases: [Wire]",
    "---",
    "# Transport",
    "",
    "## Architecture",
    "",
    "A contract paragraph. ^contract",
    "",
    "## Diagnostics",
    "[Check](id:check)",
    "",
    "```md",
    "[[CodeMissing.org]]",
    "```",
    "<!-- [[CommentMissing.org]] -->",
})
local tasks = write("Tasks.org", {
    "* Project",
    ":PROPERTIES:",
    ":ID: project",
    ":END:",
    "** DOING [#A] Transport",
    ":PROPERTIES:",
    ":ID: transport",
    ":END:",
    "[[file:Transport.md::#Architecture][A]]",
    "[[file:Transport.md::#Architecture][A again]]",
    "[[file:Transport.md::#Diagnostics][D]]",
    "** TODO [#B] Contract",
    "SCHEDULED: <2026-10-20 Tue>",
    ":PROPERTIES:",
    ":ID: contract",
    ":END:",
    "[[file:Transport.md::#^contract][Block]]",
    "** DONE General",
    "[[file:Transport.md][File]]",
    "** TODO Check",
    ":PROPERTIES:",
    ":ID: check",
    ":END:",
    "** TODO Unlinked",
    ":PROPERTIES:",
    ":ID: unlinked",
    ":END:",
    "** TODO Missing",
    "[[file:Absent.md][Absent]]",
    "** TODO Ambiguous",
    "[[file:Repeat.md::#Same][Same]]",
    "#+begin_src org",
    "[[file:CodeMissing.md][Code]]",
    "#+end_src",
    "# [[file:CommentMissing.md][Comment]]",
})
write("Repeat.md", { "# Root", "## Same", "First", "## Same", "Second" })
write("Links.md", { "# Links", "[[Wire#Architecture]]", "[[Transport#^contract]]", "[[Tasks.org#Transport]]" })
write("Hidden.org", { "* TODO Hidden", "[[file:../Transport.md][Outside nested vault]]" }, nested)
write("Note.md", { "# Other vault" }, second)
write("Tasks.org", { "* TODO Other", "[[file:Note.md][Other]]" }, second)
write(".git/Ignored.md", { "[Ignored](id:transport)" })
write(".obsidian/Ignored.md", { "[Ignored](id:transport)" })
local messages = {}
vim.notify = function(message, level)
    messages[#messages + 1] = { message = tostring(message), level = level }
end
dofile(vim.fs.joinpath(plugin_dir, "tests/helpers/native.lua")).setup({
    plugin_dir = plugin_dir,
    runtime = root,
    vaults = { first, second },
})
local paths = require("orgsidian.paths")
local index = require("orgsidian.index")
local query = require("orgsidian.context").query
local function open(path)
    vim.cmd.edit(vim.fn.fnameescape(path))

    return vim.api.nvim_get_current_buf()
end
open(transport)
require("lazy").load({ plugins = { "orgmode" } })
local function scan(vault)
    local result, failure, done
    index.scan(vault or first, function(graph, err)
        result, failure, done = graph, err, true
    end)
    assert(
        vim.wait(5000, function()
            return done
        end, 10),
        "Index did not finish"
    )
    assert(result, failure)
    assert(#result.errors == 0, vim.inspect(result.errors))
    return result
end

local graph = scan()
assert(#graph.filenames == 4, vim.inspect(graph.filenames))
assert(#graph.issues == 2, vim.inspect(graph.issues))
local context = assert(query(graph, transport, 0))
assert(#context.tasks == 4, vim.inspect(context.tasks))
assert(context.states.DOING == 1 and context.states.TODO == 2 and context.states.DONE == 1)
assert(#context.documents == 1 and vim.fs.basename(context.documents[1].object.path) == "Links.md")
assert(context.tasks[1].object.title == "Transport" and context.tasks[1].object.priority == "A")
assert(context.tasks[1].object.project == "Project")
assert(#context.tasks[1].relations == 2)
assert(#context.tasks[1].relations[1].edge.occurrences == 2)
local scheduled
for _, task in ipairs(context.tasks) do
    if task.object.title == "Contract" then
        scheduled = task.object.scheduled
    end
end
assert(scheduled and scheduled:find("2026-10-20", 1, true), tostring(scheduled))
local inverse = assert(query(graph, tasks, 4))
assert(#inverse.documents == 2, vim.inspect(inverse)) -- Transport plus the Markdown navigation note.
local check = assert(query(graph, tasks, 19))
assert(check.subject.title == "Check" and #check.documents == 1, vim.inspect(check))
assert(check.documents[1].entries[1].object.title == "Diagnostics")
local unlinked = assert(query(graph, tasks, 23))
assert(unlinked.subject.title == "Unlinked" and #unlinked.documents == 0 and #unlinked.tasks == 0)
assert(query(graph, tasks, 0).subject.title == "Project")
assert(#query(graph, tasks, 0).documents == 0, "Children must not inherit parent relations or vice versa")

-- Live buffer contents win over disk; unchanged documents reuse snapshots.
local cached = graph.documents[paths.canonical(tasks)]
local task_buf = open(tasks)
vim.api.nvim_buf_set_lines(task_buf, 4, 5, false, { "** BLOCKED [#A] Transport" })
local changed = scan()
assert(changed.documents[paths.canonical(tasks)] ~= cached)
assert(changed.documents[paths.canonical(transport)] == graph.documents[paths.canonical(transport)])
assert(query(changed, transport, 0).states.BLOCKED == 1)
local unsaved = open(vim.fs.joinpath(first, "Unsaved.md"))
vim.api.nvim_buf_set_lines(unsaved, 0, -1, false, { "# Unsaved", "[New link](id:unlinked)" })
local with_unsaved = scan()
assert(#query(with_unsaved, tasks, 23).documents == 1)
assert(vim.uv.fs_stat(vim.fs.joinpath(first, "Unsaved.md")) == nil)
assert(#scan(second).filenames == 2)
assert(#query(scan(), transport, 0).tasks == 4)

-- Refresh sees disk edits even when a clean loaded buffer still has old text.
local original_lines = vim.fn.readfile(transport)
local disk_lines = vim.deepcopy(original_lines)
disk_lines[10] = "## Changed on disk"
vim.fn.writefile(disk_lines, transport)
local disk_graph = scan()
local headings = disk_graph.documents[paths.canonical(transport)].headings
assert(headings[#headings].title == "Changed on disk")
vim.fn.writefile(original_lines, transport)
local disk_org = write("Disk.org", { "* DONE Disk task", "[[file:Repeat.md][Repeat]]" })
open(disk_org)
vim.fn.writefile({ "* BLOCKED Disk task", "[[file:Repeat.md][Repeat]]" }, disk_org)
assert(scan().documents[paths.canonical(disk_org)].headings[1].state == "BLOCKED")
local excluded = open(vim.fs.joinpath(first, ".obsidian/Ignored.md"))
vim.api.nvim_buf_set_lines(excluded, 0, -1, false, { "[Ignored unsaved](id:transport)" })
assert(scan().documents[paths.canonical(vim.fs.joinpath(first, ".obsidian/Ignored.md"))] == nil)

-- Duplicate IDs and block IDs are ambiguous, never silently attached to one
-- object. A similarly named heading is not a block-reference target.
write("Duplicate.org", {
    "* TODO First",
    ":PROPERTIES:",
    ":ID: duplicate",
    ":END:",
    "* TODO Second",
    ":PROPERTIES:",
    ":ID: duplicate",
    ":END:",
})
write("Blocks.md", { "# Blocks", "## unique", "One ^unique", "", "Two ^duplicate", "", "Three ^duplicate" })
write("Duplicate refs.md", { "[Duplicate ID](id:duplicate)", "[[Blocks#^duplicate]]", "[[Blocks#^unique]]" })
local duplicates = scan()
local ambiguous = 0
for _, issue in ipairs(duplicates.issues) do
    if issue.reason == "ambiguous" then
        ambiguous = ambiguous + 1
    end
end
assert(ambiguous == 3, vim.inspect(duplicates.issues)) -- Repeated headings, Org ID, Markdown block ID.
local unique_blocks = 0
for _, edge in ipairs(duplicates.edges) do
    if duplicates.objects[edge.target].anchor == "#^unique" then
        unique_blocks = unique_blocks + 1
    end
end
assert(unique_blocks == 1)

-- Native panel: readonly float, stable source context, refresh, split manager,
-- titles without a focus workaround, and Enter into the editor (not the panel).
open(transport)
local source_win = vim.api.nvim_get_current_win()
vim.cmd("Orgsidian panel float")
local panel = vim.api.nvim_get_current_buf()
local function ready(buf)
    assert(
        vim.wait(5000, function()
            return vim.api.nvim_buf_is_valid(buf) and vim.b[buf].orgsidian_ready
        end, 10),
        vim.inspect(messages)
    )
end
ready(panel)
assert(vim.bo[panel].filetype == "orgsidian-context" and vim.bo[panel].buftype == "nofile")
assert(not vim.bo[panel].modifiable and not vim.bo[panel].buflisted)
assert(vim.api.nvim_win_get_config(0).relative == "editor")
local function find_line(buf, text)
    for row, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
        if line:find(text, 1, true) then
            return row
        end
    end
    error("Panel row not found: " .. text)
end

local selected = find_line(panel, "BLOCKED [#A]  Transport")
vim.api.nvim_win_set_cursor(0, { selected, 0 })
vim.fn.maparg("<CR>", "n", false, true).callback()
assert(vim.api.nvim_get_current_win() == source_win)
assert(paths.canonical(vim.api.nvim_buf_get_name(0)) == paths.canonical(tasks))
assert(vim.api.nvim_win_get_cursor(0)[1] == 5)
assert(not vim.api.nvim_buf_is_valid(panel))

open(transport)
vim.cmd("Orgsidian panel split")
panel = vim.api.nvim_get_current_buf()
local panel_win = vim.api.nvim_get_current_win()
ready(panel)
assert(vim.api.nvim_win_get_config(panel_win).relative == "")
assert(vim.wait(1000, function()
    return vim.wo[panel_win].winbar ~= ""
end, 10))
local title = vim.api.nvim_eval_statusline(vim.wo[panel_win].winbar, { winid = panel_win, use_winbar = true }).str
assert(title:find("Orgsidian", 1, true) and title:find("Transport.md", 1, true), title)
vim.api.nvim_buf_set_lines(task_buf, 4, 5, false, { "** DOING [#A] Transport" })
vim.fn.maparg("r", "n", false, true).callback()
ready(panel)
assert(find_line(panel, "DOING [#A]  Transport"))
vim.api.nvim_win_set_cursor(panel_win, { find_line(panel, "DOING [#A]  Transport"), 0 })
vim.fn.maparg("<CR>", "n", false, true).callback()
assert(vim.api.nvim_get_current_win() == source_win and vim.api.nvim_win_is_valid(panel_win))
assert(vim.bo[panel].filetype == "orgsidian-context")
vim.api.nvim_set_current_win(panel_win)
vim.fn.maparg("q", "n", false, true).callback()
assert(not vim.api.nvim_win_is_valid(panel_win))

-- Closing the original editor must not make q fail on the last split window.
open(transport)
source_win = vim.api.nvim_get_current_win()
vim.cmd("Orgsidian panel split")
panel = vim.api.nvim_get_current_buf()
ready(panel)
vim.api.nvim_win_close(source_win, true)
vim.fn.maparg("q", "n", false, true).callback()
assert(vim.bo.buftype == "" and not vim.api.nvim_buf_is_valid(panel))

-- Outside a vault the command is harmless and does not open a tool window.
-- Stage 3: follow editor documents/tasks, preserve context in tools, and only
-- rescan on content changes rather than every movement within the document.
vim.cmd.cd(vim.fn.fnameescape(first))
open(transport)
source_win = vim.api.nvim_get_current_win()
vim.cmd("Orgsidian panel split")
panel, panel_win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
ready(panel)
local original_scan, scans = index.scan, 0
index.scan = function(...)
    scans = scans + 1
    return original_scan(...)
end

local function event(name, buf)
    vim.api.nvim_exec_autocmds(name, { buffer = buf or vim.api.nvim_get_current_buf() })
end

local function until_true(predicate, message)
    assert(vim.wait(5000, predicate, 10), message or vim.inspect({
        messages = messages,
        current_win = vim.api.nvim_get_current_win(),
        panel_win = panel_win,
        current = vim.api.nvim_buf_get_name(0),
        ready = vim.b[panel].orgsidian_ready,
        panel = vim.api.nvim_buf_get_lines(panel, 0, -1, false),
        windows = vim.api.nvim_list_wins(),
    }))
end

local function contains(buf, text)
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find(text, 1, true) ~= nil
end
-- The panel's URI ends in .md/.org and may resolve against the vault cwd.
-- Rendering it generates TextChanged while focused, but must not invalidate
-- the graph, or each render starts another scan indefinitely.
local initial_panel = vim.api.nvim_buf_get_lines(panel, 0, -1, false)
event("TextChanged", panel)
vim.wait(600, function()
    return false
end, 10)
assert(scans == 0, "Rendering the focused panel must not rescan the vault")
assert(vim.deep_equal(initial_panel, vim.api.nvim_buf_get_lines(panel, 0, -1, false)))
vim.api.nvim_set_current_win(source_win)
open(tasks)
vim.api.nvim_win_set_cursor(source_win, { 20, 0 })
event("CursorMoved")
until_true(function()
    return vim.b[panel].orgsidian_source == tasks and contains(panel, "CURRENT TASK") and contains(panel, "TODO  Check")
end)
local task_context = vim.api.nvim_buf_get_lines(panel, 0, -1, false)
vim.api.nvim_set_current_win(panel_win)
event("CursorMoved")
vim.wait(180, function()
    return false
end, 10)
assert(vim.deep_equal(task_context, vim.api.nvim_buf_get_lines(panel, 0, -1, false)))
assert(scans == 0, "Editor movement must not run ripgrep")
vim.api.nvim_set_current_win(source_win)
vim.api.nvim_win_set_cursor(0, { 24, 0 })
event("CursorMoved")
until_true(function()
    return contains(panel, "TODO  Unlinked")
end)
local tool = vim.api.nvim_create_buf(false, true)
vim.api.nvim_win_set_buf(source_win, tool)
event("BufEnter")
vim.wait(180, function()
    return false
end, 10)
assert(contains(panel, "TODO  Unlinked"))
open(vim.fs.joinpath(second, "Note.md"))
until_true(function()
    return contains(panel, "TODO  Other")
end)
assert(vim.b[panel].orgsidian_source == vim.fs.joinpath(second, "Note.md"))
open(transport)
until_true(function()
    return contains(panel, "DOING [#A]  Transport")
end)
local added = write("Added while open.md", { "# Added", "[Transport](id:transport)" })
open(added)
until_true(function()
    return vim.b[panel].orgsidian_source == added and contains(panel, "DOING [#A]  Transport")
end)
open(transport)
until_true(function()
    return vim.b[panel].orgsidian_source == transport and contains(panel, "DOING [#A]  Transport")
end)
vim.api.nvim_buf_set_lines(task_buf, 4, 5, false, { "** BLOCKED [#A] Transport :keep:" })
vim.api.nvim_buf_set_lines(task_buf, 0, 1, false, { "* Project [0/7]" })
event("TextChanged", task_buf)
until_true(function()
    return contains(panel, "BLOCKED [#A]  Transport")
end)
index.scan = original_scan

-- Native completion updates CLOSED and parent cookies, preserves tags and
-- unrelated unsaved text, and never saves the document behind the user's back.
vim.api.nvim_set_current_win(panel_win)
local function select_task(text)
    ready(panel)
    vim.api.nvim_win_set_cursor(panel_win, { find_line(panel, text), 0 })
end

local function press(key)
    vim.fn.maparg(key, "n", false, true).callback()
end
select_task("BLOCKED [#A]  Transport")
press("t")
until_true(function()
    return vim.b[panel].orgsidian_ready and contains(panel, "DONE [#A]  Transport")
end)
assert(vim.api.nvim_get_current_win() == panel_win)
assert(contains(task_buf, "CLOSED:") and contains(task_buf, ":keep:"))
assert(contains(task_buf, "Project [2/7]"), vim.inspect(vim.api.nvim_buf_get_lines(task_buf, 0, 1, false)))
assert(vim.bo[task_buf].modified)
assert(not table.concat(vim.fn.readfile(tasks), "\n"):find("CLOSED:", 1, true))
assert(contains(panel, "DONE [#A]  Transport"))
assert(vim.api.nvim_get_current_line():find("DONE [#A]  Transport", 1, true), "Selection must survive sorting")

local input = vim.fn.input
vim.fn.input = function()
    return "C"
end
press("p")
vim.fn.input = input
until_true(function()
    return vim.b[panel].orgsidian_ready and contains(panel, "DONE [#C]  Transport")
end)
assert(vim.api.nvim_get_current_win() == panel_win)
press("d")
assert(vim.fs.basename(vim.api.nvim_buf_get_name(0)) == "orgcalendar", vim.inspect(messages))
local before_cancel = vim.api.nvim_buf_get_lines(task_buf, 0, -1, false)
vim.api.nvim_win_close(0, true)
until_true(function()
    return vim.api.nvim_get_current_win() == panel_win and vim.b[panel].orgsidian_ready
end)
assert(vim.deep_equal(before_cancel, vim.api.nvim_buf_get_lines(task_buf, 0, -1, false)))
press("s")
assert(vim.fs.basename(vim.api.nvim_buf_get_name(0)) == "orgcalendar", vim.inspect(messages))
press("<CR>")
until_true(function()
    return vim.api.nvim_get_current_win() == panel_win
        and vim.b[panel].orgsidian_ready
        and contains(panel, "Scheduled:")
end)
press("d")
press("<CR>")
until_true(function()
    return vim.api.nvim_get_current_win() == panel_win and vim.b[panel].orgsidian_ready and contains(panel, "Deadline:")
end)
press("d")
press("r") -- Native calendar clears a date.
until_true(function()
    return vim.api.nvim_get_current_win() == panel_win
        and vim.b[panel].orgsidian_ready
        and not contains(panel, "Deadline:")
end)

-- Actions resolve the live object by identity, not a stale rendered row.
local snapshot = assert(query(scan(), transport, 0)).tasks
local target
for _, entry in ipairs(snapshot) do
    if entry.object.id == "transport" then
        target = entry.object
    end
end
assert(target)
vim.api.nvim_buf_set_lines(task_buf, 0, 0, false, { "#+title: Unsaved title" })
local action_done, action_error
require("orgsidian.ui.actions").run(target, "state", function(err)
    action_done, action_error = true, err
end)
until_true(function()
    return action_done
end)
assert(not action_error, action_error)
assert(
    contains(task_buf, "** CANCELLED [#C] Transport") and contains(task_buf, ":keep:"),
    vim.inspect(vim.api.nvim_buf_get_lines(task_buf, 0, -1, false))
)
assert(contains(task_buf, "#+title: Unsaved title"))
assert(vim.api.nvim_get_current_win() == panel_win)

-- Duplicate titles without an ID must never change an arbitrary task.
local duplicate_path = write("Action duplicates.org", { "* TODO Same", "* TODO Same" })
local duplicate = require("orgsidian.document").parse(duplicate_path, vim.fn.readfile(duplicate_path)).headings[1]
action_done, action_error = nil, nil
require("orgsidian.ui.actions").run(duplicate, "state", function(err)
    action_done, action_error = true, err
end)
until_true(function()
    return action_done
end)
assert(action_error and action_error:find("ambiguous", 1, true), tostring(action_error))
assert(not vim.bo[paths.loaded_buffer(duplicate_path)].modified)

-- Repeating tasks retain Orgmode's native date reset and history handling.
local recurring_path = write("Recurring.org", {
    "* BLOCKED Recurring",
    "SCHEDULED: <2026-10-01 Thu +1d>",
    ":PROPERTIES:",
    ":ID: recurring",
    ":END:",
})
local recurring = require("orgsidian.document").parse(recurring_path, vim.fn.readfile(recurring_path)).headings[1]
action_done, action_error = nil, nil
require("orgsidian.ui.actions").run(recurring, "state", function(err)
    action_done, action_error = true, err
end)
until_true(function()
    return action_done
end)
assert(not action_error, action_error)
local recurring_buf = assert(paths.loaded_buffer(recurring_path))
assert(contains(recurring_buf, "* TODO Recurring"))
assert(contains(recurring_buf, "2026-10-02") and contains(recurring_buf, "LAST_REPEAT"))
assert(vim.bo[recurring_buf].modified and vim.fn.readfile(recurring_path)[1] == "* BLOCKED Recurring")

-- Read-only targets fail before opening prompts or making changes.
vim.bo[recurring_buf].readonly = true
action_done, action_error = nil, nil
require("orgsidian.ui.actions").run(recurring, "state", function(err)
    action_done, action_error = true, err
end)
until_true(function()
    return action_done
end)
assert(action_error and action_error:find("read-only", 1, true))
vim.bo[recurring_buf].readonly = false
vim.api.nvim_set_current_win(panel_win)
press("q")

open(write("outside.md", { "# Outside" }, root))
local windows = #vim.api.nvim_list_wins()
vim.cmd("Orgsidian panel")
assert(#vim.api.nvim_list_wins() == windows)
assert(messages[#messages].message:find("inside an Obsidian vault", 1, true))
vim.cmd("Orgsidian panel invalid")
assert(messages[#messages].message:find("Usage:", 1, true))

-- Background indexing uses the scanned vault's TODO keywords and priorities.
vim.secure.read = function(path)
    return table.concat(vim.fn.readfile(path), "\n")
end

local function configure_org(vault, orgmode)
    local config = "return " .. vim.inspect({ orgmode = orgmode })

    return write(".orgsidian.lua", vim.split(config, "\n"), vault)
end

local first_options = {
    org_todo_keywords = { "WORKING", "|", "DONE" },
    org_priority_highest = "1",
    org_priority_default = "2",
    org_priority_lowest = "3",
}
configure_org(first, first_options)
configure_org(second, { org_todo_keywords = { "NEXT", "|", "DONE" } })
local status_note = write("Status.md", { "# Task status" })
local status_task = write("Status.org", { "* WORKING [#1] Ship MVP", "[[file:Status.md]]" })
local file_todo = write("File keywords.org", {
    "#+TODO: LOCAL | FINISHED",
    "* FINISHED File-specific task",
    "[[file:Status.md]]",
})
open(vim.fs.joinpath(second, "Tasks.org"))

local native_config = require("orgmode.config")
local other_options = native_config.opts
local other_keywords = native_config:get_todo_keywords()
local other_priorities = native_config:get_priorities()
local background = scan(first)
local status_key = paths.canonical(status_task)
local working = background.documents[status_key].headings[1]
local finished = background.documents[paths.canonical(file_todo)].headings[1]
assert(working.state == "WORKING" and not working.done, vim.inspect(working))
assert(working.title == "Ship MVP" and working.priority == "1", vim.inspect(working))
assert(finished.state == "FINISHED" and finished.done, vim.inspect(finished))
assert(query(background, status_note, 0).states.WORKING == 1)
assert(native_config.opts == other_options and native_config:get_todo_keywords() == other_keywords)
assert(native_config:get_priorities() == other_priorities)

-- Reload reclassifies unchanged Org files and republishes the graph to views.
open(status_note)
local note_key = paths.canonical(status_note)
local before_reload = scan(first)
assert(before_reload.documents[status_key] == background.documents[status_key])
first_options.org_todo_keywords = { "TODO", "|", "WORKING", "DONE" }
configure_org(first, first_options)
vim.cmd("Orgsidian reload")

assert(
    vim.wait(5000, function()
        local current = index.get(first)

        return current and current.documents[status_key].headings[1].done
    end, 10),
    "Reload did not update the cached TODO state"
)
local reloaded = index.get(first)
assert(reloaded.documents[status_key].headings[1].state == "WORKING")
assert(reloaded.documents[note_key] == before_reload.documents[note_key])
assert(vim.fn.readfile(status_task)[1] == "* WORKING [#1] Ship MVP")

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
print("Orgsidian index, reverse relationships and panel integration tests passed")
