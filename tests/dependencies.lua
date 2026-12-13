-- Run from the repository root: nvim --headless -u NONE -i NONE -l tests/dependencies.lua
vim.opt.rtp:prepend(assert(vim.uv.cwd()))

local notifications = {}
local configured = 0
local loads = 0

vim.notify = function(message, level, opts)
    notifications[#notifications + 1] = { message = message, level = level, title = opts.title }
end

-- Dependency stubs and notification assertions.
local function provide(name, loader)
    package.loaded[name] = nil
    package.preload[name] = function()
        loads = loads + 1
        return loader()
    end
end

local function missing(name)
    provide(name, function()
        error("module '" .. name .. "' not found", 0)
    end)
end

local function valid(name)
    provide(name, function()
        return {
            setup = function()
                configured = configured + 1
            end,
        }
    end)
end

local function error_contains(text)
    local notification = assert(notifications[#notifications])
    assert(notification.message:find(text, 1, true), notification.message)
    assert(notification.level == vim.log.levels.ERROR and notification.title == "Orgsidian")
end

-- Requiring Orgsidian alone must not load its dependencies.
missing("obsidian")
missing("orgmode")

local plugin = require("orgsidian")
assert(loads == 0, "Requiring Orgsidian must not load dependencies")

-- Both missing plugins are reported in one actionable notification.
assert(plugin.setup({ orgmode = {}, obsidian = {} }) == false)
assert(#notifications == 1, "Aggregate dependency failures into one notification")
assert(configured == 0, "Do not configure any plugin when a required dependency is unavailable")
error_contains("obsidian-nvim/obsidian.nvim")
error_contains("nvim-orgmode/orgmode")
error_contains(":Lazy")

-- An available plugin must not appear among the failures.
valid("obsidian")
notifications = {}

assert(plugin.setup({ orgmode = {}, obsidian = {} }) == false)
assert(#notifications == 1)
error_contains("nvim-orgmode/orgmode")
assert(not notifications[1].message:find("obsidian-nvim/obsidian.nvim", 1, true))

-- A failed Lua loader can be repaired and retried within the same session.
local repaired = false

provide("orgmode", function()
    if not repaired then
        error("dependency initialization failed", 0)
    end
    return { setup = function() end }
end)

assert(plugin.setup({ orgmode = {}, obsidian = {} }) == false)
error_contains("dependency initialization failed")

repaired = true
assert(plugin.setup({ orgmode = {} }) == true, "A failed Lua loader must not prevent retry after repair")

-- A loaded table without the required API is rejected.
provide("orgmode", function()
    return {}
end)

assert(plugin.setup({ orgmode = {}, obsidian = {} }) == false)
error_contains("does not provide setup()")

-- A non-table module is rejected without raising an indexing error.
provide("orgmode", function()
    return true
end)

assert(plugin.setup({ orgmode = {}, obsidian = {} }) == false)
error_contains("does not provide setup()")

-- A profile checks and configures only its selected dependency.
missing("obsidian")
valid("orgmode")
notifications = {}
local before = loads
assert(plugin.setup({ orgmode = {} }) == true)
assert(loads == before + 1 and configured == 1 and #notifications == 0)

-- Setup with neither section requires no native plugins.
missing("orgmode")
local before_empty = loads
local options = { nested = { value = "original" } }
assert(plugin.setup(options) == true)
assert(loads == before_empty and configured == 1 and #notifications == 0)

-- Stored configuration is independent of the caller's table.
options.nested.value = "changed"

local config = require("orgsidian.config")
assert(config.options.nested.value == "original")

-- Invalid options preserve the previous configuration and do not load plugins.
local previous_loads = loads

assert(not pcall(plugin.setup, false))
assert(config.options.nested.value == "original" and loads == previous_loads)

-- A subsequent empty setup replaces rather than merges the old configuration.
assert(plugin.setup({}) == true and next(config.options) == nil)

print("PASS: deferred loading, missing/broken/incompatible dependencies, one notification, retry and setup validation")
