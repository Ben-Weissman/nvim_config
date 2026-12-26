# nvim-config

My Neovim config, based on [kickstart.nvim](https://github.com/nvim-lua/kickstart.nvim) (MIT, see
`LICENSE.md`; kickstart's own README is in `KICKSTART_README.md`). Made for C/C++ work in **git**
repositories (WSL), with the feel of a VS Code setup (clangd, clang-format, git signs).

Needs **Neovim 0.12+** (uses the built-in plugin manager `vim.pack`; tested with 0.13.0).

## Features
- **C/C++ with clangd only** (default arguments). `*.h` and `*.cc` open as C++.
- **Format like VS Code + xaver.clang-format**: on save only the *changed lines* (compared with the
  last git commit), on paste the pasted lines, `<Space>f` the whole file or the selection. Style is inline in
  `lua/custom/format_changed.lua`.
- **Git**: change signs, staging and blame with gitsigns (`init.lua`), diff against the last commit, stage a
  file, status / commits / branches in Telescope (`lua/custom/git.lua`), git status in the file tree.
- **Session per workspace** (`lua/custom/session.lua`): start plain `nvim` in a repository and your buffers,
  splits and tabs come back. Stored in `~/.local/state/nvim/sessions/`, one per repository (outside a
  repository: one per folder). `nvim file.c` skips the session.
- **Harpoon** (one list per start folder), **nvim-tree** on the right, **treesitter-context**, built-in **undo tree**.
- **Search** (`lua/custom/search.lua`): file search and grep cover the whole repository, from any subfolder.
  Only dotfiles and the file types in `FILE_EXTENSIONS`; files excluded by `.gitignore` are left out.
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
| `<Space>gd` / `<Space>ga` / `<Space>go` | Git: diff against the last commit, stage file, change overlay |
| `<Space>gA` / `<Space>gC` | Git: stage everything, commit (asks for the message) |
| `<Space>gs` / `<Space>gc` / `<Space>gf` / `<Space>gb` | Git: status, commits, commits of this file, branches |
| `<Space>hs` / `<Space>hr` / `<Space>hp` / `<Space>hb` | Git change under the cursor: stage, reset, preview, blame line |
| `]h` / `[h`, `gH` | Next / previous change, reset change |
| `<Space>sf`, `<Space>sg` | Find files, grep (whole repository) |

## Setup
1. Clone into `~/.config/nvim`.
2. Tools on PATH (not installed by this config): `rg`, `fd`, `tree-sitter` (CLI 0.26.1+, for parsers),
   `ty`, `biome`, `git`, `clang-format`. Mason installs `lua-language-server`, `ruff` and a fallback `clangd`.
3. Optional environment variable (e.g. in `~/.bashrc`):
   ```bash
   export NVIM_CLANG_FORMAT=/path/to/your/clang-format # default: clang-format from PATH
   ```
4. Start `nvim`; plugins install on the first start, versions are pinned in `nvim-pack-lock.json`.

## Notes
- Format on save compares with the last commit (HEAD). A new file is formatted completely; files in
  `.gitignore` and files outside a repository are not formatted on save.
- Nothing is staged automatically: new, renamed and deleted files are staged when you say so.
