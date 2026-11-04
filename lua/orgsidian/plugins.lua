local M = {}

---@class orgsidian.Plugin
---@field module string Lua module to configure.
---@field opts? table Native options; an independent copy is passed to setup.
---@field enabled? boolean Defaults to true.
---@field config? fun(plugin: any, opts: table) Replaces the default plugin.setup(opts).

---Validate the entire list before any plugin is configured.
---@param plugins? orgsidian.Plugin[]
function M.validate(plugins)
    vim.validate("opts.plugins", plugins, "table", true)
    if plugins == nil then
        return
    end

    assert(vim.islist(plugins), "opts.plugins must be a list")
    local modules = {}

    for index, plugin in ipairs(plugins) do
        local name = ("opts.plugins[%d]"):format(index)
        vim.validate(name, plugin, "table")
        vim.validate(name .. ".module", plugin.module, "string")
        vim.validate(name .. ".opts", plugin.opts, "table", true)
        vim.validate(name .. ".enabled", plugin.enabled, "boolean", true)
        vim.validate(name .. ".config", plugin.config, "function", true)

        assert(plugin.module:match("%S"), name .. ".module must not be empty")
        assert(not modules[plugin.module], name .. ": duplicate module " .. plugin.module)
        assert(
            plugin.module ~= "obsidian" and plugin.module ~= "orgmode",
            name .. ": use opts." .. plugin.module .. " for the core plugin"
        )
        modules[plugin.module] = true
    end
end

---Configure enabled additions in their declared order, after the core plugins.
---@param plugins? orgsidian.Plugin[]
---@return boolean success
---@return string? error
function M.setup(plugins)
    for _, spec in ipairs(plugins or {}) do
        if spec.enabled ~= false then
            local loaded, plugin = pcall(require, spec.module)

            if not loaded then
                -- Allow another attempt after repairing a failed Lua loader.
                package.loaded[spec.module] = nil
                local message = ("Orgsidian could not load additional plugin '%s':\n%s"):format(
                    spec.module,
                    tostring(plugin)
                )
                return false,
                    message .. "\nDeclare its repository in your plugin manager's dependencies and install it."
            end

            local configure = spec.config
            if not configure then
                if type(plugin) ~= "table" or type(plugin.setup) ~= "function" then
                    return false,
                        ("Orgsidian: additional plugin '%s' has no setup(). Supply a config callback."):format(
                            spec.module
                        )
                end

                configure = function(module, opts)
                    module.setup(opts)
                end
            end

            local ok, err = pcall(configure, plugin, vim.deepcopy(spec.opts or {}))
            if not ok then
                return false,
                    ("Orgsidian could not configure additional plugin '%s':\n%s"):format(spec.module, tostring(err))
            end
        end
    end

    return true
end

return M
