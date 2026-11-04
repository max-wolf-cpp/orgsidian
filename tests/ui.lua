-- Requires installed native plugins; run: nvim --headless -u NONE -i NONE -l tests/ui.lua
local plugin_dir = assert(vim.uv.cwd())
vim.opt.rtp:prepend(plugin_dir)
vim.opt.swapfile = false
vim.opt.hidden = true
vim.opt.loadplugins = true
vim.cmd("filetype plugin on")

local root = vim.fn.tempname()
local vault = vim.fs.joinpath(root, "vault")
vim.fn.mkdir(vim.fs.joinpath(vault, ".obsidian"), "p")

local note = vim.fs.joinpath(vault, "Note 100%.md")
local tasks = vim.fs.joinpath(vault, "Tasks.org")
vim.fn.writefile({ "# Note", "Text" }, note)
vim.fn.writefile({ "* TODO Test", "[[file:Note 100%.md][Note]]" }, tasks)

local messages = {}
local prepared = {}
local backend_calls = 0
local cleanups = 0
local fail_cleanup = false
local panel_events = {}

vim.notify = function(message, level)
    messages[#messages + 1] = { message = tostring(message), level = level }
end

vim.api.nvim_create_autocmd("User", {
    pattern = "OrgsidianPanelChanged",
    callback = function(event)
        panel_events[#panel_events + 1] = event.data
    end,
})

local ui = {
    annotations = { mode = "block" },
    panel = { mode = "split", border = "single" },
    prepare = function(buf)
        prepared[buf] = true
    end,
    org_backend = function(buf)
        assert(vim.api.nvim_buf_get_name(buf) == tasks)
        backend_calls = backend_calls + 1

        return require("orgmode").instance(),
            function()
                cleanups = cleanups + 1

                if fail_cleanup then
                    error("Host cleanup failed", 0)
                end
            end
    end,
}

dofile(vim.fs.joinpath(plugin_dir, "tests/helpers/native.lua")).setup({
    plugin_dir = plugin_dir,
    runtime = root,
    vaults = { vault },
    ui = ui,
})

local function wait_for(predicate)
    assert(vim.wait(5000, predicate, 10), vim.inspect(messages))
end

-- Public defaults/overrides drive standalone rendering and the source title.
vim.cmd.edit(vim.fn.fnameescape(note))
local source_buf = vim.api.nvim_get_current_buf()
local source_win = vim.api.nvim_get_current_win()
local namespace = vim.api.nvim_get_namespaces()["orgsidian.annotations"]

wait_for(function()
    return vim.b[source_buf].orgsidian_footer_ready
        and #vim.api.nvim_buf_get_extmarks(source_buf, namespace, 0, -1, {}) > 0
end)
assert(prepared[source_buf])
assert(package.loaded["features.window_titles"] == nil)
assert(package.loaded["config.orgmode.workspace"] == nil)

vim.cmd("Orgsidian panel")
local panel = vim.api.nvim_get_current_buf()
local panel_win = vim.api.nvim_get_current_win()

wait_for(function()
    return vim.b[panel].orgsidian_ready
end)
assert(vim.api.nvim_win_get_config(panel_win).relative == "")

local title = vim.api.nvim_eval_statusline(vim.wo[panel_win].winbar, { winid = panel_win, use_winbar = true }).str
assert(title == "Orgsidian · Note 100%.md", title)
assert(panel_events[#panel_events].source == note)
assert(panel_events[#panel_events].buf == panel)
assert(panel_events[#panel_events].win == panel_win)
vim.fn.maparg("q", "n", false, true).callback()

vim.cmd("Orgsidian panel float")
assert(vim.api.nvim_win_get_config(0).relative == "editor")
assert(vim.api.nvim_win_get_config(0).border[1] == "┌", vim.inspect(vim.api.nvim_win_get_config(0).border))
vim.fn.maparg("q", "n", false, true).callback()
assert(vim.api.nvim_get_current_win() == source_win)

-- Repeating setup preserves the user's session mode and does not add watchers.
vim.cmd("Orgsidian annotations off")
local buffers_autocmds = #vim.api.nvim_get_autocmds({ group = "OrgsidianBuffers" })
local annotations_autocmds = #vim.api.nvim_get_autocmds({ group = "OrgsidianAnnotations" })

assert(require("orgsidian").setup({ ui = ui }))
assert(#vim.api.nvim_get_autocmds({ group = "OrgsidianBuffers" }) == buffers_autocmds)
assert(#vim.api.nvim_get_autocmds({ group = "OrgsidianAnnotations" }) == annotations_autocmds)
assert(#vim.api.nvim_buf_get_extmarks(source_buf, namespace, 0, -1, {}) == 0)

-- Backend hooks keep their cleanup until a native action or calendar finishes.
local object = require("orgsidian.document").parse(tasks, vim.fn.readfile(tasks)).headings[1]
local actions = require("orgsidian.ui.actions")
local finished, failure

actions.run(object, "state", function(err)
    finished, failure = true, err
end)

wait_for(function()
    return finished
end)
assert(not failure, failure)
assert(backend_calls == 1 and cleanups == 1)

local task_buf = require("orgsidian.paths").loaded_buffer(tasks)
assert(vim.bo[task_buf].modified)
assert(vim.api.nvim_buf_get_lines(task_buf, 0, 1, false)[1] == "* DOING Test")
assert(vim.fn.readfile(tasks)[1] == "* TODO Test")
assert(vim.api.nvim_get_current_win() == source_win)

finished, failure = false, nil
actions.run(object, "deadline", function(err)
    finished, failure = true, err
end)
assert(vim.fs.basename(vim.api.nvim_buf_get_name(0)) == "orgcalendar")
assert(cleanups == 1)
vim.api.nvim_win_close(0, true)

wait_for(function()
    return finished
end)
assert(not failure, failure)
assert(backend_calls == 2 and cleanups == 2)
assert(vim.api.nvim_get_current_win() == source_win)

-- Host cleanup errors still complete the action and release the panel caller.
finished, failure = false, nil
fail_cleanup = true
actions.run(object, "state", function(err)
    finished, failure = true, err
end)

wait_for(function()
    return finished
end)
assert(failure and failure:find("Host cleanup failed", 1, true))
assert(backend_calls == 3 and cleanups == 3)
assert(vim.api.nvim_get_current_win() == source_win)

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
print("PASS: standalone UI settings, titles, hooks, idempotence, native actions and cleanup")
