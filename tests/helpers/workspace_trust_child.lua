-- Used only by tests/workspace_trust.lua in a child with isolated state.
local plugin_dir, vault, expected_state = unpack(arg)
vim.opt.rtp:prepend(plugin_dir)

local actual_state = vim.fs.normalize(vim.fn.stdpath("state"))
assert(vim.startswith(actual_state:lower(), (expected_state .. "/"):lower()), actual_state)
vim.fn.mkdir(actual_state, "p")

local path = vim.fs.joinpath(vault, ".orgsidian.lua")
local config = require("orgsidian.config")
local workspace = require("orgsidian.workspace")
config.setup({ obsidian = { notes_subdir = "Global" } })

local prompts = 0

vim.fn.confirm = function()
    prompts = prompts + 1

    return 1
end

local function write(name)
    vim.fn.writefile({
        "vim.g.trust_runs = (vim.g.trust_runs or 0) + 1",
        'return { obsidian = { notes_subdir = "' .. name .. '" } }',
    }, path)
end

local function allow()
    local buf = vim.fn.bufadd(path)
    vim.fn.bufload(buf)

    assert(vim.secure.trust({ action = "allow", bufnr = buf }))
    vim.api.nvim_buf_delete(buf, { force = true })
end

-- An untrusted file is not executed; its cached refusal does not prompt again.
write("First")
assert(workspace.load(vault).status == "untrusted")
assert(prompts == 1 and vim.g.trust_runs == nil)
workspace.load(vault)
assert(prompts == 1)

-- A trusted version executes, while an edited version needs fresh approval.
allow()
assert(workspace.reload(vault).options.obsidian.notes_subdir == "First")
assert(vim.g.trust_runs == 1)

write("Changed content")
assert(workspace.reload(vault).status == "untrusted")
assert(prompts == 2 and vim.g.trust_runs == 1)

-- Explicit denial is honored without a prompt or reuse of old local settings.
assert(vim.secure.trust({ action = "deny", path = path }))
assert(workspace.reload(vault).status == "untrusted")
assert(prompts == 2 and vim.g.trust_runs == 1)

allow()
assert(workspace.reload(vault).options.obsidian.notes_subdir == "Changed content")
assert(vim.g.trust_runs == 2)

-- Opening View during filetype detection must leave the settings ready for :trust.
write("After View")
vim.fn.confirm = function(_, choices)
    assert(choices:find("&view", 1, true))
    return 2
end

vim.cmd("filetype on")
vim.api.nvim_create_autocmd("FileType", {
    pattern = "markdown",
    once = true,
    callback = function()
        assert(workspace.reload(vault).status == "untrusted")
    end,
})

local note = vim.fs.joinpath(vault, "note.md")
vim.fn.writefile({ "# Note" }, note)
vim.cmd.edit(vim.fn.fnameescape(note))

local canonical = require("orgsidian.paths").canonical
local focused = vim.wait(2000, function()
    return canonical(vim.api.nvim_buf_get_name(0)) == canonical(path)
end)
assert(focused, "View did not focus the settings buffer")
assert(vim.g.trust_runs == 2)

vim.cmd.trust()
assert(workspace.reload(vault).options.obsidian.notes_subdir == "After View")
assert(vim.g.trust_runs == 3)
print("Native trust allow/change/deny checks passed")
