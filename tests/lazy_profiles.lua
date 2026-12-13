-- Run from the plugin root: nvim --headless -u NONE -i NONE -l tests/lazy_profiles.lua
local repo = assert(vim.uv.cwd())
local mode, root = arg[1], arg[2]

if not mode then
    root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local script = vim.fs.joinpath(repo, "tests/lazy_profiles.lua")

    for _, profile in ipairs({ "obsidian", "orgmode", "independent", "both", "none" }) do
        local child = vim.system({
            vim.v.progpath,
            "--headless",
            "-u",
            "NONE",
            "-i",
            "NONE",
            "-l",
            script,
            profile,
            root,
        }, {
            env = { XDG_STATE_HOME = vim.fs.joinpath(root, "state", profile) },
            text = true,
        }):wait(20000)

        assert(child.code == 0, (child.stdout or "") .. (child.stderr or ""))
    end

    assert(vim.uv.fs_realpath(root) and vim.fs.basename(root) ~= "")
    vim.fn.delete(root, "rf")
    print("PASS: separate lazy.nvim profiles and inline vault settings")
    return
end

local installed = vim.fs.joinpath(vim.fn.stdpath("data"), "lazy")
local runtime = vim.fs.joinpath(root, mode)
vim.fn.mkdir(runtime, "p")
vim.opt.rtp:prepend(vim.fs.joinpath(installed, "lazy.nvim"))
vim.opt.loadplugins = true
vim.opt.swapfile = false
vim.opt.hidden = true
vim.opt.conceallevel = 2
vim.cmd("filetype plugin on")

local function write(path, lines)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(lines, path)
end

local function open(path)
    vim.cmd.edit(vim.fn.fnameescape(path))
end

local first = vim.fs.joinpath(runtime, "First vault")
local second = vim.fs.joinpath(runtime, "Second vault")
local opts = {
    obsidian = (mode == "obsidian" or mode == "both") and { legacy_commands = false } or nil,
    orgmode = (mode == "orgmode" or mode == "independent" or mode == "both") and {} or nil,
    vault = {
        workspaces = {
            [first] = { name = "First", obsidian = { notes_subdir = "First notes" } },
            [second] = { name = "Second", obsidian = { notes_subdir = "Second notes" } },
        },
    },
}
local spec = { { dir = repo, name = "orgsidian", opts = opts } }
if mode == "orgmode" then
    spec[1].opts = function()
        return opts
    end
elseif mode == "independent" then
    spec[#spec + 1] = { "obsidian-nvim/obsidian.nvim", lazy = true }
end

local errors = {}
vim.notify = function(message, level)
    if level == vim.log.levels.ERROR then
        errors[#errors + 1] = tostring(message)
    end
end

local clean = vim.env.ORGSIDIAN_TEST_INSTALL == "1"
require("lazy").setup(spec, {
    root = clean and vim.fs.joinpath(runtime, "lazy") or installed,
    lockfile = vim.fs.joinpath(runtime, "lazy-lock.json"),
    pkg = { cache = vim.fs.joinpath(runtime, "pkg.lua") },
    install = { missing = clean },
    checker = { enabled = false },
    change_detection = { enabled = false },
    readme = { enabled = false },
})

local plugins = require("lazy.core.config").plugins
assert((plugins["obsidian.nvim"] ~= nil) == (opts.obsidian ~= nil or mode == "independent"))
assert((plugins.orgmode ~= nil) == (opts.orgmode ~= nil))

if mode == "obsidian" then
    -- Each vault is recognized solely from its inline settings.
    for _, vault in ipairs({ first, second }) do
        local note = vim.fs.joinpath(vault, "Note.md")
        write(note, { "# Note" })
        open(note)
        assert(vim.b.obsidian_buffer)
        assert(vim.fs.basename(vault):find(Obsidian.workspace.name, 1, true))
        assert(Obsidian.opts.notes_subdir == Obsidian.workspace.name .. " notes")
    end
    assert(package.loaded.orgmode == nil and vim.fn.exists(":OrgClockUpdate") == 0)
elseif mode == "both" then
    -- The full profile keeps cross-format navigation and views in inline vaults.
    local note = vim.fs.joinpath(first, "Note.md")
    write(note, { "# Note", "[[Task.org#Example task]]" })
    write(vim.fs.joinpath(first, "Task.org"), { "* TODO Example task" })
    open(note)

    local link = require("orgsidian.link").markdown("[[Task.org#Example task]]")
    assert(#require("orgsidian.navigation").resolve(link, "markdown") == 1)
    vim.cmd("Orgsidian panel")
    assert(vim.wait(5000, function()
        return vim.b.orgsidian_ready
    end))
    assert(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("Example task", 1, true))
elseif opts.orgmode and not opts.obsidian then
    -- The editor commands work with an installed Orgmode alone.
    local task = vim.fs.joinpath(runtime, "Task.org")
    write(task, {
        "* Project [hh:mm]",
        "** DONE Task",
        ":LOGBOOK:",
        "CLOCK: [2026-10-20 Tue 10:00]--[2026-10-20 Tue 11:30] => 1:30",
        ":END:",
    })
    open(task)
    vim.cmd("OrgClockUpdate")
    assert(vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] == "* Project [1:30]")
    assert(package.loaded.obsidian == nil)
end

assert(#errors == 0, vim.inspect(errors))
