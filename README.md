# Orgsidian

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

I like Obsidian for my notes and Org mode for my tasks. Each works well on
its own.

But when I'm reading a design note, I want to jump straight to the task it
mentions. And a week later, when I'm staring at `TODO Build prototype`, I'd
really like to find the part of the note that says *what I'm supposed to build*.

Orgsidian is my attempt to make that round trip easy in Neovim. Write the
link once and you can find your way back from the other side.

[![The Paper Harbor design note and Org tasks side by side, with a preview of Build prototype and its backlink to Transport](doc/media/overview.png)](doc/media/overview.png)

You can install either plugin on its own or use both together.

- **[Just Obsidian](#vault-configuration)** — Keep work notes in `Notes/`
    and personal notes in `Journal/`. Set this up in Neovim with
    `vault.workspaces` or give each vault its own `.orgsidian.lua`.
- **[Just Orgmode](#time-totals)** — Add `[hh:mm]` to a project heading to see
    the time you've logged on it and all its subtasks, even outside a vault.
- **[Both](#navigation)** — Jump from a Markdown note to an Org task, follow
    the backlink, or reschedule the task right from the note's context panel.

It's still a **work in progress**, but there's already enough here for everyday
use. [Suggestions, feature requests, and criticism](https://github.com/max-wolf-cpp/orgsidian/issues)
are all welcome :)

## Requirements

- **Neovim** — See the [tested setup](#tested-setup).
- **[obsidian.nvim](https://github.com/obsidian-nvim/obsidian.nvim)** or
    **[orgmode](https://github.com/nvim-orgmode/orgmode)** — Install both for
    links between Markdown and Org, backlinks, previews, file footers, and
    the context panel.
- **Git** — Used by lazy.nvim to install plugins and by Orgmode to fetch its
    Tree-sitter grammar.
- **Org Tree-sitter parser** — Required for Org features. If Orgmode needs to
    build it, put a supported C compiler on `PATH`.
- **ripgrep** (`rg` on `PATH`) — Required for the relationship index when you
    use both plugins.

## Installation

### lazy.nvim

With package support enabled, lazy.nvim installs only the integrations you
select in `opts`. This example enables both.

```lua
return {
    "max-wolf-cpp/orgsidian",
    opts = {
        obsidian = { legacy_commands = false },
        orgmode = {},
    },
}
```

Orgsidian calls each plugin's `setup()` for you. Put its usual options under
the matching key. An empty table selects the plugin with its defaults.
To install just one, keep only its key in `opts`.

- For **Obsidian only**, use `opts = { obsidian = { legacy_commands = false } }`.
- For **Orgmode only**, use `opts = { orgmode = {} }`.

Restart Neovim when you change which integrations are enabled. If you use
Obsidian's syntax UI, set `conceallevel` to 1 or 2 in Markdown windows.

lazy.nvim reads `opts` while resolving the plugin list. If you use an
`opts` function, keep calls that need native plugins inside callbacks or
configuration functions that run after installation.

If you've disabled lazy.nvim's package support or its `lazy` package source,
list the plugins you use in `dependencies`. This example includes both.

```lua
dependencies = {
    "obsidian-nvim/obsidian.nvim",
    "nvim-orgmode/orgmode",
},
```

### Other plugin managers

Install Orgsidian and the dependencies for your selected integrations, put them
on `runtimepath`, and pass the same options directly to `setup()`.

```lua
require("orgsidian").setup({
    obsidian = { legacy_commands = false },
    orgmode = {},
})
```

## Vault configuration

You can keep the entire setup in your Neovim config. List vault roots and their
overrides in `vault.workspaces`, alongside the global options in the same plugin spec.
An existing directory listed here is recognized as a vault even when it has
neither a `.obsidian` directory nor a `.orgsidian.lua` file.

```lua
opts = {
    obsidian = {
        legacy_commands = false,
        new_notes_location = "notes_subdir",
        note_id_func = function(title)
            return title or os.date("%Y-%m-%d-%H-%M-%S")
        end,
    },
    orgmode = {},
    vault = {
        workspaces = {
            ["~/Vaults/Work"] = {
                name = "Work",
                obsidian = { notes_subdir = "Notes" },
                orgmode = { org_agenda_files = { "Tasks/**/*.org" } },
            },
            ["~/Vaults/Personal"] = {
                obsidian = { notes_subdir = "Journal" },
            },
        },
    },
},
```

Run `:Obsidian new Sunset` in either vault. The same command creates
`Notes/Sunset.md` at work and `Journal/Sunset.md` in the personal vault.

![Creating a note called Sunset in two vaults, each with its own notes folder](doc/media/vaults.gif)

Alternatively, put overrides in the vault itself. For example, a work vault
might keep notes in `Notes/`, templates in `Templates/`, and Org files for the
agenda in `Tasks/`.

Here's what that vault's `.orgsidian.lua` looks like. If you only use Obsidian,
you can keep just `name` and `obsidian`.

```lua
return {
    name = "Work",
    obsidian = {
        notes_subdir = "Notes",
        templates = { folder = "Templates" },
    },
    orgmode = {
        org_agenda_files = { "Tasks/**/*.org" },
        org_default_notes_file = "Tasks/inbox.org",
    },
    formatter = { format_on_save = true },
}
```

1. Save the file at the vault root and open a Markdown, Quarto, or Org file there.
2. When Neovim prompts, choose **View** and review the Lua code. It runs with
    the permissions of your Neovim session.
3. If you trust the contents, run `:trust` in the settings file, then
    `:Orgsidian reload`. Repeat this step after saving and reviewing any changes.

### How vault settings work

- **Discovery** — Orgsidian looks up from the current file for the nearest
    configured vault root, `.orgsidian.lua` file, or `.obsidian` directory.
    Nested vaults get their own settings, agenda, and index.
- **Overrides** — Global defaults are applied first, then inline workspace
    options, then any trusted `.orgsidian.lua`. Orgsidian merges maps and
    replaces lists. Obsidian applies its own workspace merge rules.
- **Obsidian workspaces** — Orgsidian switches workspaces as you open notes.
    If you set `obsidian.workspaces` or `obsidian.dir` globally, Obsidian manages
    workspaces itself and the vault's local `obsidian` section has no effect.
- **Org files** — Agenda, inbox, and capture paths start at the vault root.
    The default agenda scans `**/*.org` and skips nested vaults. The default
    inbox is `inbox.org`. Set `org_agenda_files = {}` locally to skip discovery.
- **Custom markers** — Set `vault.marker` and `vault.marker_type` (`"file"` or
    `"directory"`) globally, or supply `vault.find_root(directory)`. The settings
    file is still called `.orgsidian.lua`.
- **Migrating from `.obsidian/nvim.json`** — Move your values into the matching
    Lua sections, using native Obsidian option names under `obsidian`. Keep the
    `.obsidian` directory if you use it as a vault marker.

## Navigation

Say you have `** TODO [#A] Build prototype` in `Tasks/Project.org`. In the same
vault, add a link to that heading in `Notes/Design.md`.

```markdown
## Transport

For the first demo, send a message between two browser tabs over WebSockets.

[[Tasks/Project.org#Build prototype]]
```

1. Press `gf` on the link to jump to **Build prototype**.
2. On the task, run `:Orgsidian panel`. The **Transport** section of
    `Design.md` is already there as a backlink.
3. Select **Transport** and press `<CR>` to jump back to that section.

![Following the link with gf, then returning to Transport through the task's backlink](doc/media/navigation.gif)

You can also start from Org or link to a more specific target.

| From | Link | Opens |
| --- | --- | --- |
| Markdown | `[[Tasks/Project.org]]` | An Org file |
| Markdown | `[[Tasks/Project.org#custom-id]]` | A heading by `CUSTOM_ID` |
| Markdown | `[Task](id:project-task-id)` | A heading by `ID` |
| Org | `[[file:../Notes/Design.md][Design]]` | A Markdown note |
| Org | `[[file:../Notes/Design.md::#Transport][Section]]` | A section |
| Org | `[[file:../Notes/Design.md::#^bell][Chime]]` | A block |

- `gf` works in both directions. You can also use Orgmode's open-at-point
    mapping or `:Obsidian follow_link`. Same-format links use the native plugins.
- Direct Org paths load only the target file. ID and filename searches stay
    inside the current vault. If several targets match, a picker lets you choose.
- Navigation sees unsaved changes in open buffers.

## Backlinks and the context panel

Run `:Orgsidian panel split` in `Design.md`. The panel lists tasks and
documents linked to the note. Press `<C-w>L` in the panel to move it to the
right. Switch to an Org file and it follows the heading under your cursor.

[![The context panel beside Design.md, with the priority, scheduled date, and deadline for Build prototype](doc/media/context-panel.png)](doc/media/context-panel.png)

- `<CR>` opens the selected result.
- `t` changes the task state and `p` sets its priority.
- `s` schedules the task and `d` sets a deadline.
- `r` refreshes the panel and `q` closes it.

Task edits use Orgmode's own actions and stay **unsaved in the Org buffer**.
Open the task and save it when you're ready.

<details>
<summary>Watch a task change from TODO to DOING in the panel and the note</summary>

![Changing the state with t and the priority with p while the note stays open](doc/media/task-actions.gif)

</details>

### Previews and file totals

Look under **First crossing**. Two tasks fit in the preview, and `+1` means
there's a third. Run `:Orgsidian annotations block` to see all three.

The footer counts tasks, linked files, and unresolved links across the whole
note. It includes the Org files behind the tasks. The previews and footer
are virtual text and never get written to your files.

![Task previews under the headings in Playtest.md and a footer with four tasks grouped by state](doc/media/previews.png)

<details>
<summary>Watch the previews move beside the headings and expand into blocks</summary>

![Switching between line and block previews to reveal the third task, Rehearse the crossing](doc/media/annotation-modes.gif)

</details>

### Commands

| Command | Action |
| --- | --- |
| `:Orgsidian panel [float\|split]` | Open the panel in a float (default) or a split. |
| `:Orgsidian refresh` | Rescan the current vault and update its views. |
| `:Orgsidian reload` | Apply the current vault's Lua settings again. |
| `:Orgsidian annotations {line\|block\|after\|below\|off}` | Switch preview styles. `after` and `below` position line previews. `off` keeps the panel and footer. |

## Time totals

How much time did the whole project take? Add `[hh:mm]` to any Org heading.
Orgsidian adds up its own `CLOCK` entries and those of every task nested
under it, as deep as the outline goes. This works in ordinary Org files
outside vaults too.

![First demo totals two hours, including an hour and a half for the paper prototype and its subtasks](doc/media/time-totals.png)

In this example, the prototype took 15 minutes to set up, 45 minutes to cut
out the piers, and 30 minutes to fold the boat. That's `[1:30]`. The half-hour
rehearsal brings **First demo** to `[2:00]`, even though the rehearsal has no
marker of its own.

<details>
<summary>Watch Orgsidian calculate both totals as you type <code>[hh:mm]</code></summary>

![Adding time markers to the prototype and its parent in Orgmode, with the underlying clock entries visible](doc/media/clock-update.gif)

</details>

Here's a shorter version you can try in an Org file.

```org
* First demo [hh:mm]
** DONE Build prototype [hh:mm]
:LOGBOOK:
CLOCK: [2026-10-20 Tue 10:00]--[2026-10-20 Tue 11:30] => 1:30
:END:
** DONE Test in two browsers
:LOGBOOK:
CLOCK: [2026-10-20 Tue 11:30]--[2026-10-20 Tue 12:00] => 0:30
:END:
```

- Totals update automatically as you edit or clock in and out. A running
    clock contributes whole minutes.
- Use `:OrgClockUpdate` or `<leader>oxt` to recalculate immediately. Only the
    totals and tag spacing change. Save the buffer as usual to keep the changes.
- Existing standalone `[H:MM]` totals keep updating. Remove one to stop
    showing a total on that heading.

## Org formatting

- `<leader>of` formats the whole file. Use `gq` for a range.
- The formatter aligns tags and tables and recalculates durations on closed
    `CLOCK` entries. Set `orgmode.org_tags_column` to `79` to put the first
    colon of each tag group in column 80.
- Set `formatter.format_on_save = true` globally or per vault to format on
    write. It's off by default. Time totals update either way.

## More options

Run `:help orgsidian` or browse [the full reference](doc/orgsidian.txt) for
defaults, examples, and the Lua API.

For the screenshots I used Catppuccin Mocha, Iosevka Term Nerd Font,
`render-markdown.nvim`, and `org-bullets.nvim`. All are optional.

| Global option | Purpose |
| --- | --- |
| `obsidian`, `orgmode` | Pass native options and set global defaults. |
| `vault` | Set per-vault options in `workspaces`, change discovery, or limit Org agenda and capture to vaults. |
| `formatter` | Enable formatting on save. |
| `ui` | Adjust the panel, preview layout, spacing, and limits. |
| `visual` | Customize highlights, agenda styles, checkboxes, and Org conceal settings. |
| `navigation` | Supply callbacks for Org file lookup and Markdown workspace selection. |
| `plugins` | Configure additional Lua plugins in order. |

For example, to use [org-bullets.nvim](https://github.com/nvim-orgmode/org-bullets.nvim),
add the repository to `dependencies` and its Lua module and options to `opts.plugins`.

```lua
return {
    "max-wolf-cpp/orgsidian",
    dependencies = { "nvim-orgmode/org-bullets.nvim" },
    opts = {
        orgmode = {},
        plugins = {
            { module = "org-bullets", opts = { concealcursor = false } },
        },
    },
}
```

## Known limitations and troubleshooting

- **Moving files** — Links between formats stay within one vault. An Org
    `id:` link still works after you move a task and save it in the same vault.
    Update path links by hand after moving or renaming files.
- **Slow lookups** — Searching by Org ID or a short filename can scan the
    whole vault. Direct paths avoid that scan.
- **Duplicate task titles** — Give each task an `ID` or `CUSTOM_ID` so the
    panel knows which one to edit.
- **Missing ripgrep** — Make sure Neovim can find `rg` on `PATH`, then run
    `:Orgsidian refresh`.
- **Invalid Obsidian paths** — Orgsidian reports the problem and keeps the last
    working workspace for that vault. Fix the path and run `:Orgsidian reload`.
- **Parser build errors on Windows** — If Orgmode reports `Access is denied`
    while replacing the parser, check directory permissions and close other
    Neovim instances using the parser before retrying.
- **Git sync** — Orgsidian provides the optional `sync` settings to other
    integrations. It doesn't run Git sync itself.

## Tested setup

So far, I've only tested Orgsidian on **Windows 11** with **Neovim 0.12.6**.
If you try it on another setup, I'd love to hear how it goes.

## License

[MIT](LICENSE).
