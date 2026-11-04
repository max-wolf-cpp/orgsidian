-- Run from the repository root: nvim --headless -u NONE -i NONE -l tests/vault.lua
vim.opt.rtp:prepend(assert(vim.uv.cwd()))
vim.opt.hidden = true
vim.opt.swapfile = false

local vault = require("orgsidian.vault")
local config = require("orgsidian.config")

local original_cwd = assert(vim.uv.cwd())
local root = vim.fs.normalize(vim.fn.tempname())

vim.fn.mkdir(root, "p")

local root_identity = vim.fs.normalize(assert(vim.uv.fs_realpath(root)))

local function directory(relative)
    local path = vim.fs.joinpath(root, relative)

    vim.fn.mkdir(path, "p")

    return path
end

local function write(relative, lines)
    local path = vim.fs.joinpath(root, relative)

    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(lines or {}, path)

    return path
end

local first = directory("first")
local nested = directory("first/nested")
local second = directory("second")
local outside = directory("outside")

for _, path in ipairs({ first, nested, second }) do
    vim.fn.mkdir(path .. "/.obsidian", "p")
end

local note = write("first/Папка с пробелами/Заметка.md", { "# Notes" })

write("outside/.obsidian", { "This is a file, not the default directory marker." })

-- Default discovery uses the nearest directory marker and keeps nested vaults separate.
assert(vault.find_root_for_path(note) == first)
assert(vault.find_root_for_path(nested .. "/note.org") == nested)
assert(vault.find_root_for_dir(nested) == nested)
assert(vault.find_root_for_path(first) == first)
assert(vault.find_root_for_path(outside .. "/note.md") == nil)
assert(vault.find_root_for_path(first .. "/not-created/yet/note.org") == first)
assert(vault.is_root(first) and vault.is_root(nested))
assert(not vault.is_root(vim.fs.dirname(note)))

-- Named buffers follow their own path, even when cwd belongs to another vault.
local named = vim.api.nvim_create_buf(true, false)

vim.api.nvim_buf_set_name(named, note)
vim.api.nvim_set_current_buf(named)
vim.cmd.cd(vim.fn.fnameescape(second))

assert(vault.find_root() == first)
assert(vault.find_root(named) == first)

-- Unnamed normal buffers use cwd; tools, URI paths and invalid buffers do not.
local unnamed = vim.api.nvim_create_buf(true, false)

vim.api.nvim_set_current_buf(unnamed)

assert(vault.find_root() == second)

vim.bo[unnamed].buftype = "nofile"

assert(vault.find_root() == nil)
assert(vault.find_root_for_path("term://session") == nil)
assert(vault.find_root_for_path("") == nil)

vim.api.nvim_buf_delete(unnamed, { force = true })

assert(vault.find_root(unnamed) == nil)

-- A different directory marker replaces the default rather than adding a fallback.
local custom = directory("custom")

directory("custom/.vault")
config.setup({ vault = { marker = ".vault" } })

assert(vault.find_root_for_path(custom .. "/tasks.org") == custom)
assert(vault.find_root_for_path(note) == nil)
assert(vault.is_root(custom))

-- File markers are recognized without executing or loading their contents.
local file_root = directory("file-marker")
local marker = write("file-marker/.orgsidian.lua", { "vim.g.orgsidian_vault_marker_executed = true" })

config.setup({ vault = { marker = ".orgsidian.lua", marker_type = "file" } })

assert(vault.find_root_for_path(file_root .. "/tasks.org") == file_root)
assert(vim.g.orgsidian_vault_marker_executed == nil)
assert(not vault.is_root(custom))

-- Marker changes take effect immediately; discovery has no stale root cache.
vim.fn.delete(marker)

assert(not vault.is_root(file_root))

write("file-marker/.orgsidian.lua")

assert(vault.is_root(file_root))

-- A resolver receives an absolute directory and overrides marker discovery completely.
write("first/Папка с пробелами/vault.flag")

local callback_directory

config.setup({
    vault = {
        find_root = function(start)
            callback_directory = start

            return vim.fs.root(start, { "vault.flag" })
        end,
    },
})

assert(vault.find_root_for_path(note) == vim.fs.dirname(note))
assert(callback_directory == vim.fs.dirname(note))
assert(
    vault.find_root_for_path(second .. "/note.md") == nil,
    "Do not fall back to .obsidian after resolver returns nil"
)

-- Relative input paths are resolved against cwd before the resolver is called.
vim.cmd.cd(vim.fn.fnameescape(root))

assert(vault.find_root_for_path("first/Папка с пробелами/Заметка.md") == vim.fs.dirname(note))
assert(callback_directory == vim.fs.dirname(note))

-- Resolver errors and invalid roots are reported without escaping into buffer callbacks.
local notifications = {}

vim.notify = function(message, level, opts)
    notifications[#notifications + 1] = { message = message, level = level, title = opts.title }
end

config.setup({
    vault = {
        find_root = function()
            error("resolver failure", 0)
        end,
    },
})

assert(vault.find_root_for_path(note) == nil)
assert(vault.find_root_for_path(note) == nil)
assert(#notifications == 1, "Repeated lookup errors must not spam notifications")
assert(notifications[1].message:find("resolver failure", 1, true))
assert(notifications[1].level == vim.log.levels.ERROR and notifications[1].title == "Orgsidian")

for _, invalid_root in ipairs({ true, "relative/root", root .. "/missing", outside }) do
    config.setup({
        vault = {
            find_root = function()
                return invalid_root
            end,
        },
    })

    assert(vault.find_root_for_path(note) == nil)
end

-- Invalid detection options do not replace a working configuration.
config.setup({ vault = { marker = ".vault" } })

local previous = config.options
local invalid_options = {
    false,
    { marker = "" },
    { marker = ".." },
    { marker = "folder/marker" },
    { marker = false },
    { marker_type = "link" },
    { find_root = true },
}

for _, options in ipairs(invalid_options) do
    assert(not pcall(config.setup, { vault = options }))
    assert(config.options == previous)
end

assert(vault.find_root_for_path(custom .. "/tasks.org") == custom)

-- Resetting configuration restores the default detector and respects Windows path identity.
config.setup({})

assert(vault.find_root_for_path(note) == first)

if vim.fn.has("win32") == 1 then
    assert(vault.is_root(first:upper()))

    config.setup({
        vault = {
            find_root = function()
                return first
            end,
        },
    })

    assert(vault.is_root(first:upper()))
end

-- Public setup applies the rule before native plugin configuration runs.
for _, name in ipairs({ "orgmode", "obsidian" }) do
    package.preload[name] = function()
        return {
            setup = function()
                assert(vault.find_root_for_path(custom .. "/tasks.org") == custom)
            end,
        }
    end
end

assert(require("orgsidian").setup({ vault = { marker = ".vault" }, orgmode = {}, obsidian = {} }))

vim.cmd.cd(vim.fn.fnameescape(original_cwd))
vim.cmd("%bwipeout!")

assert(vim.fs.normalize(assert(vim.uv.fs_realpath(root))) == root_identity)
assert(vim.fs.dirname(root_identity) ~= root_identity)

vim.fn.delete(root, "rf")

print(
    "PASS: default/custom/file markers, nested roots, buffers, resolver overrides/errors, validation and live changes"
)
