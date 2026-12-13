-- Package specs are evaluated before Orgsidian is on runtimepath.
local function integration(repository, option)
    local dependency = { repository }

    dependency.enabled = function()
        local spec = require("lazy.core.config").spec
        local owner

        for _, plugin in pairs(spec.plugins) do
            if plugin.enabled == dependency.enabled then
                for _, id in ipairs(plugin._.frags) do
                    local fragment = spec.meta.fragments:get(id)

                    if fragment.spec == dependency then
                        owner = spec.meta.frag_to_meta[fragment.pid]
                    elseif not rawget(fragment.spec, "optional") then
                        -- Another spec can use this plugin independently of Orgsidian.
                        return true
                    end
                end

                break
            end
        end

        return owner ~= nil and require("lazy.core.plugin").values(owner, "opts", false)[option] ~= nil
    end

    return dependency
end

-- selene: allow(mixed_table)
return {
    "max-wolf-cpp/orgsidian",

    specs = {
        integration("obsidian-nvim/obsidian.nvim", "obsidian"),
        integration("nvim-orgmode/orgmode", "orgmode"),
    },

    opts = {},
}
