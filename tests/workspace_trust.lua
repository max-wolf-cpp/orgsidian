-- Run: nvim --headless -u NONE -i NONE -l tests/workspace_trust.lua
local plugin_dir = assert(vim.uv.cwd())
local root = vim.fs.normalize(vim.fn.tempname())
local vault = vim.fs.joinpath(root, "vault")
local state = vim.fs.joinpath(root, "state")
local script = vim.fs.joinpath(plugin_dir, "tests/helpers/workspace_trust_child.lua")

vim.fn.mkdir(vault, "p")
vim.fn.mkdir(state, "p")

-- The child's own state directory keeps the user's trust database untouched.
local result = vim.system({
    vim.v.progpath,
    "--headless",
    "-u",
    "NONE",
    "-i",
    "NONE",
    "-l",
    script,
    plugin_dir,
    vault,
    state,
}, {
    env = { XDG_STATE_HOME = state, NVIM_APPNAME = "orgsidian-trust-test" },
    text = true,
    timeout = 15000,
}):wait()

assert(result.code == 0, (result.stdout or "") .. (result.stderr or ""))
assert((result.stdout .. result.stderr):find("Native trust allow/change/deny checks passed", 1, true))
assert(vim.uv.fs_realpath(root) and vim.fs.basename(root) ~= "")
vim.fn.delete(root, "rf")
print("PASS: real Neovim trust in isolated state, content changes and refusal without execution")
