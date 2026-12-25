# nvim-config

My Neovim config, based on [kickstart.nvim](https://github.com/nvim-lua/kickstart.nvim) (MIT, see
`LICENSE.md`; kickstart's own README is in `KICKSTART_README.md`). Made for C/C++ work in **Perforce**
workspaces over SSH, with the feel of a VS Code setup (clangd, clang-format, Perforce extension).

Needs **Neovim 0.12+** (uses the built-in plugin manager `vim.pack`; tested with 0.13.0).

## Features
- **C/C++ with clangd only** (same arguments as a typical VS Code clangd setup). `*.h` and `*.cc` open as C++.
- **Format like VS Code + xaver.clang-format**: on save only the *changed lines* (compared with the Perforce
  have revision), on paste the pasted lines, `<Space>f` the whole file or the selection. Style is inline in
  `lua/custom/format_changed.lua`.
- **Perforce without a plugin** (`lua/custom/perforce.lua`): `p4 edit` at the first change of a read-only
  file, `p4 add` on the first save of a new file, add/delete from the file tree, diff against the have
  revision, change signs in the sign column.
- **Session per workspace** (`lua/custom/session.lua`): start plain `nvim` in a workspace and your buffers,
  splits and tabs come back. Stored in `<workspace root>/nvim_session/session.vim` (outside a workspace:
  `~/.local/state/nvim/sessions/`). `nvim file.c` skips the session.
- **Harpoon** (one list per start folder), **nvim-tree** on the right, **treesitter-context**, built-in **undo tree**.
- **Search with focus** (`lua/custom/search.lua`): file search and grep cover the whole workspace, but the
  folders in `SEARCH_LEVELS` (e.g. a sub-project) are read and ranked first. Only the file types in
  `FILE_EXTENSIONS`.
- **Telescope references** (`grr`) with the reference word highlighted in the preview.
- **One Dark Pro** (`onedark_dark`), OSC 52 clipboard over SSH (copy goes to your local clipboard).
- Python: ty + ruff. JSON: biome. Lua: lua_ls.

## Keys (leader = Space)
| Key | What |
|---|---|
| `grd` / `grr` / `gri` / `grt` | Definition / references / implementation / type definition |
| `grn` / `gra` | Rename / code action |
| `<Space>f` | Format file (or selection) |
| `<Space>e` | File tree |
| `<Space>a`, `<Space>m`, `<Space>1`..`4`, `[m` / `]m` | Harpoon: add, menu, jump, prev / next |
| `<Space><Space>` | Open buffers |
| `<Space>cb` | Close buffer (keeps the window) |
| `<Space>u` | Undo tree |
| `<Space>tc`, `[x` | Toggle context / jump to it |
| `<Space>pd` / `<Space>pe` / `<Space>pa` / `<Space>po` | Perforce: diff, edit, add, change overlay |
| `]h` / `[h`, `gH` | Next / previous change, reset change |
| `<Space>sf`, `<Space>sg` | Find files, grep (whole workspace, results from the `SEARCH_LEVELS` folders first) |

## Setup
1. Clone into `~/.config/nvim`.
2. Tools on PATH (not installed by this config): `rg`, `fd`, `tree-sitter` (CLI 0.26.1+, for parsers),
   `ty`, `biome`, `p4`, `clang-format`. Mason installs `lua-language-server`, `ruff` and a fallback `clangd`.
3. Optional environment variables (e.g. in `~/.bashrc`):
   ```bash
   export NVIM_CLANGD=/path/to/your/clangd             # default: clangd from PATH / Mason
   export NVIM_CLANG_FORMAT=/path/to/your/clang-format # default: clang-format from PATH
   ```
4. Perforce: set `P4CONFIG` (e.g. `.p4config`). The folder with that file is the workspace root.
5. Start `nvim`; plugins install on the first start, versions are pinned in `nvim-pack-lock.json`.

## Notes
- `p4 edit` happens at the first change, not at save: Neovim checks the file permission before any
  "before save" hook runs.
- Format on save needs a working `p4` (the changed lines come from the have revision). Without it nothing
  is formatted on save.
- Renaming in nvim-tree is not sent to Perforce.
