-- Run from the repository root: nvim --headless -u NONE -i NONE -l tests/plugins.lua
vim.opt.rtp:prepend(assert(vim.uv.cwd()))

local calls = {}
local notifications = {}
local received = {}

vim.notify = function(message, level, opts)
    notifications[#notifications + 1] = { message = message, level = level, title = opts.title }
end

-- Stubs record the observable setup order and the options received by each module.
local function provide(name, module)
    package.loaded[name] = nil
    package.preload[name] = function()
        return module
    end
end

local function standard(name)
    provide(name, {
        setup = function(opts)
            calls[#calls + 1] = name
            received[name] = opts
        end,
    })
end

local function reset()
    calls = {}
    notifications = {}
    received = {}
end

standard("orgmode")
standard("obsidian")
standard("extra-first")
standard("extra-second")

local plugin = require("orgsidian")
local config = require("orgsidian.config")

-- Core setup precedes additions; additions retain the declared order.
assert(plugin.setup({
    orgmode = {},
    obsidian = { workspaces = {} },
    plugins = {
        { module = "extra-second", opts = { enabled = false } },
        { module = "extra-first", opts = { values = { "one", "two" } } },
    },
}))
assert(vim.deep_equal(calls, { "orgmode", "obsidian", "extra-second", "extra-first" }))
assert(received["extra-second"].enabled == false, "Native enabled options are separate from the descriptor flag")
assert(vim.deep_equal(received["extra-first"].values, { "one", "two" }))

-- A disabled descriptor must not even require its module.
reset()
package.preload["disabled-extra"] = function()
    error("disabled module must not be loaded")
end

assert(plugin.setup({ plugins = { { module = "disabled-extra", enabled = false } } }))
assert(#calls == 0 and #notifications == 0 and package.loaded["disabled-extra"] == nil)

-- Missing options invoke native defaults; repeated setup without additions skips them.
assert(plugin.setup({ plugins = { { module = "extra-first" } } }))
assert(next(received["extra-first"]) == nil)
reset()
assert(plugin.setup())
assert(#calls == 0)

-- A custom config callback replaces native setup and receives its own option copy.
reset()
local callback = function()
    return "unchanged"
end
local module = { native = true }
provide("custom-extra", module)

local options = {
    plugins = {
        {
            module = "custom-extra",
            opts = { nested = { value = "original" }, callback = callback },
            config = function(loaded, opts)
                assert(loaded == module and opts.callback == callback)
                opts.nested.value = "native mutation"
                calls[#calls + 1] = "custom-config"
            end,
        },
    },
}

assert(plugin.setup(options))
assert(vim.deep_equal(calls, { "custom-config" }))
assert(options.plugins[1].opts.nested.value == "original")
assert(config.options.plugins[1].opts.nested.value == "original")

-- Custom configuration also supports modules that export a function, not a table.
provide("function-extra", callback)
assert(plugin.setup({
    plugins = {
        {
            module = "function-extra",
            config = function(loaded)
                assert(loaded() == "unchanged")
            end,
        },
    },
}))

-- Validate all descriptors before touching the current configuration or any plugin.
reset()
local previous = config.options
local invalid_lists = {
    false,
    { keyed = { module = "extra-first" } },
    { "extra-first" },
    { { module = "" } },
    { { module = "extra-first", opts = false } },
    { { module = "extra-first", enabled = "yes" } },
    { { module = "extra-first", config = true } },
    { { module = "extra-first" }, { module = "extra-first" } },
    { { module = "orgmode" } },
    { { module = "obsidian" } },
}

for _, descriptors in ipairs(invalid_lists) do
    assert(not pcall(plugin.setup, { orgmode = {}, plugins = descriptors }))
    assert(config.options == previous and #calls == 0)
end

-- A missing addition produces one actionable error and stops later additions.
reset()
package.preload["missing-extra"] = function()
    error("module 'missing-extra' not found", 0)
end

assert(plugin.setup({ plugins = { { module = "missing-extra" }, { module = "extra-first" } } }) == false)
assert(#calls == 0 and #notifications == 1)
assert(notifications[1].message:find("missing-extra", 1, true))
assert(notifications[1].message:find("dependencies", 1, true))
assert(notifications[1].level == vim.log.levels.ERROR and notifications[1].title == "Orgsidian")

-- A failing Lua loader is retried after repair without clearing its cached failure manually.
reset()
local repaired = false
package.preload["repaired-extra"] = function()
    if not repaired then
        error("temporary loader failure", 0)
    end
    return { setup = function() end }
end

assert(plugin.setup({ plugins = { { module = "repaired-extra" } } }) == false)
repaired = true
assert(plugin.setup({ plugins = { { module = "repaired-extra" } } }))

-- A module without setup needs an explicit config callback.
reset()
provide("incompatible-extra", {})

assert(plugin.setup({ plugins = { { module = "incompatible-extra" } } }) == false)
assert(#notifications == 1 and notifications[1].message:find("config callback", 1, true))

-- A native setup failure follows the same reporting and stop behavior.
reset()
provide("failing-extra", {
    setup = function()
        error("native extra setup failed", 0)
    end,
})

assert(plugin.setup({ plugins = { { module = "failing-extra" }, { module = "extra-first" } } }) == false)
assert(#calls == 0 and #notifications == 1)
assert(notifications[1].message:find("native extra setup failed", 1, true))
-- An exception in custom configuration is reported once and stops the remaining list.
reset()

assert(plugin.setup({
    plugins = {
        {
            module = "extra-first",
            config = function()
                error("custom configuration failed", 0)
            end,
        },
        { module = "extra-second" },
    },
}) == false)
assert(#calls == 0 and #notifications == 1)
assert(notifications[1].message:find("extra-first", 1, true))
assert(notifications[1].message:find("custom configuration failed", 1, true))

print("PASS: plugin order, native options, custom config, disabled entries, copy isolation, validation and errors")
