-- Requires native plugins; run: nvim --headless -u NONE -i NONE -l tests/visual.lua
local plugin_dir = assert(vim.uv.cwd())
vim.opt.rtp:prepend(plugin_dir)
vim.opt.swapfile = false
vim.opt.hidden = true
vim.opt.loadplugins = true
vim.cmd("filetype plugin on")

local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
local path = vim.fs.joinpath(root, "Visual.org")
vim.fn.writefile({
    "#+title: Test title",
    "#+category: Work",
    "* TODO [#A] Heading",
    "- [ ] Todo",
    "- [x] Done",
    "- [-] Half",
}, path)

local messages = {}
local provider
local register_provider = vim.api.nvim_set_decoration_provider

vim.notify = function(message, level)
    messages[#messages + 1] = { message = tostring(message), level = level }
end

vim.api.nvim_set_decoration_provider = function(namespace, callbacks)
    if namespace == vim.api.nvim_create_namespace("OrgCheckboxes") then
        provider = callbacks
    end

    return register_provider(namespace, callbacks)
end

local accent = "#123456"
local calls = 0
local visual = {
    highlights = function()
        calls = calls + 1

        return {
            VisualTestAccent = { fg = accent, bold = true },
            VisualTestTodo = { link = "DiagnosticWarn" },
        }
    end,
    agenda = {
        overdue = "VisualTestOverdue",
        hint = "VisualTestHint",
        filter = "VisualTestFilter",
        now = "VisualTestNow",
    },
    org = { conceallevel = 2, concealcursor = "" },
    checkboxes = {
        symbols = {
            todo = { "T", "VisualTestTodo" },
            done = { "D", "DiagnosticOk" },
            half = { "H", "DiagnosticInfo" },
        },
    },
}

dofile(vim.fs.joinpath(plugin_dir, "tests/helpers/native.lua")).setup({
    plugin_dir = plugin_dir,
    runtime = root,
    vaults = { root },
    visual = visual,
})

local plugin = require("orgsidian")
local function configure(value)
    assert(plugin.setup({ visual = value }))
end

-- Highlights are native definitions; callbacks are evaluated again on theme changes.
assert(vim.api.nvim_get_hl(0, { name = "VisualTestAccent" }).fg == tonumber("123456", 16))
assert(vim.api.nvim_get_hl(0, { name = "VisualTestAccent" }).bold)
assert(vim.api.nvim_get_hl(0, { name = "VisualTestTodo" }).link == "DiagnosticWarn")
assert(calls == 1)

accent = "#654321"
vim.cmd.colorscheme("default")
assert(calls == 2)
assert(vim.api.nvim_get_hl(0, { name = "VisualTestAccent" }).fg == tonumber("654321", 16))
configure(visual)
assert(#vim.api.nvim_get_autocmds({ group = "OrgsidianVisuals", event = "ColorScheme" }) == 1)

-- Queries ship with the plugin, not the user's after/ directory.
vim.wo.conceallevel = 1
vim.wo.concealcursor = "n"
vim.cmd.edit(vim.fn.fnameescape(path))
local buf = vim.api.nvim_get_current_buf()
assert(vim.wo.conceallevel == 2 and vim.wo.concealcursor == "")

local query = vim.treesitter.query.get("org", "highlights")
local syntax = vim.treesitter.get_parser(buf, "org"):parse()[1]:root()
local captures = {}

for id, node, metadata in query:iter_captures(syntax, buf, 0, -1) do
    local name = query.captures[id]

    if name == "org.directive.title" or name == "org.directive.value" then
        captures[name] = vim.treesitter.get_node_text(node, buf)
    elseif name == "org.priority.highest" and tonumber(metadata.priority) == 4098 then
        captures.priority = true
    end
end

assert(captures["org.directive.title"] == "Test title", vim.inspect(captures))
assert(captures["org.directive.value"] == "Work", vim.inspect(captures))
assert(captures.priority, vim.inspect(captures))

-- Whole-checkbox overlays use native syntax ranges, including both brackets.
local marks = {}
local set_mark = vim.api.nvim_buf_set_extmark
local namespace = vim.api.nvim_create_namespace("OrgCheckboxes")

vim.api.nvim_buf_set_extmark = function(target, ns, row, col, options)
    if ns == namespace and options.ephemeral then
        marks[#marks + 1] = { row = row, col = col, options = options }

        return 0
    end

    return set_mark(target, ns, row, col, options)
end

vim.api.nvim_win_set_cursor(0, { 4, 0 })
provider.on_start()
assert(provider.on_win(nil, 0, buf) ~= false)

for row = 3, 5 do
    provider.on_line(nil, 0, buf, row)
end

vim.api.nvim_buf_set_extmark = set_mark
assert(#marks == 3, vim.inspect(marks))
assert(marks[1].options.virt_text == nil, "Cursor row keeps the original checkbox")
assert(marks[1].options.end_col - marks[1].col == 3)
assert(marks[2].options.virt_text[1][1] == "[D]")
assert(marks[2].options.hl_group == "DiagnosticOk")
assert(marks[3].options.virt_text[1][1] == "[H]")

-- Native agenda lines keep their data while receiving independent visual ranges.
local Line = require("orgmode.agenda.view.line")
local Token = require("orgmode.agenda.view.token")
local Date = require("orgmode.objects.date")
local function line(group, content, metadata)
    local result = Line:new({ hl_group = group, metadata = metadata })
    result.line_nr = 1
    result:add_token(Token:new(content))

    return result
end

local function has(compiled, group)
    for _, highlight in ipairs(compiled.highlights) do
        if highlight.hlgroup == group then
            return highlight
        end
    end
end

local deadline = line("@org.agenda.deadline", { content = "Deadline task" }, {
    agenda_item = { headline_date = Date.today():add({ day = -1 }) },
})
assert(has(deadline:compile(), "VisualTestOverdue"))
assert(deadline.hl_group == "@org.agenda.deadline")
deadline.metadata.agenda_item.headline_date = Date.today()
assert(has(deadline:compile(), "@org.agenda.deadline"))
assert(not has(deadline:compile(), "VisualTestOverdue"))

local hint = line(nil, { content = 'Press "r" to update search', hl_group = "@org.agenda.header" })
assert(has(hint:compile(), "VisualTestHint"))
assert(hint.tokens[1].hl_group == "@org.agenda.header")

local search = line(nil, { content = "Headlines with TAGS match: работа", hl_group = "@org.agenda.header" })
local filter = assert(has(search:compile(), "VisualTestFilter"))
assert(filter.range.start_col == #"Headlines with TAGS match: " + 1)
assert(filter.range.end_col == #search.tokens[1].content + 1)

local now = line(nil, { content = require("orgmode.config").org_agenda_current_time_string })
local wrapped = Line.compile
configure(visual)
assert(Line.compile == wrapped)
assert(has(now:compile(), "VisualTestNow"))

local external_calls = 0
Line.compile = function(...)
    external_calls = external_calls + 1

    return wrapped(...)
end
configure(visual)
assert(has(now:compile(), "VisualTestNow"))
assert(external_calls == 1)
assert(#now:compile().highlights == 1, "Adapters must not nest their highlight ranges")

-- Removing visual options disables adapters/providers and restores window values.
configure(nil)
assert(not has(now:compile(), "VisualTestNow"))
assert(provider.on_line == nil)
assert(vim.wo.conceallevel == 1 and vim.wo.concealcursor == "n")

configure({ org = { conceallevel = 2, concealcursor = "" } })
vim.wo.conceallevel = 3
vim.wo.concealcursor = "v"
configure(nil)
assert(vim.wo.conceallevel == 3 and vim.wo.concealcursor == "v")

-- Overrides are owned narrowly: unrelated user changes survive their removal.
vim.api.nvim_set_hl(0, "VisualRestore", { fg = "#010203" })
configure({ highlights = { VisualRestore = { fg = "#040506" } } })
assert(vim.api.nvim_get_hl(0, { name = "VisualRestore" }).fg == tonumber("040506", 16))
configure(nil)
assert(vim.api.nvim_get_hl(0, { name = "VisualRestore" }).fg == tonumber("010203", 16))

configure({ highlights = { VisualRestore = { fg = "#040506" } } })
vim.api.nvim_set_hl(0, "VisualRestore", { fg = "#070809" })
configure(nil)
assert(vim.api.nvim_get_hl(0, { name = "VisualRestore" }).fg == tonumber("070809", 16))

-- Runtime callback failures produce a readable setup error and allow a retry.
assert(not plugin.setup({ visual = {
    highlights = function()
        error("palette failed", 0)
    end,
} }))
assert(messages[#messages].message:find("palette failed", 1, true))
configure(visual)

vim.api.nvim_set_decoration_provider = register_provider

for _, client in ipairs(vim.lsp.get_clients()) do
    client:stop(true)
end

vim.cmd("%bwipeout!")
vim.cmd.cd(vim.fn.fnameescape(plugin_dir))
assert(vim.uv.fs_realpath(root) and vim.fs.basename(root) ~= "")
vim.fn.delete(root, "rf")
print("PASS: configured highlights, theme refresh, queries, checkboxes and native agenda adapters")
