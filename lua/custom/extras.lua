-- Overview: extra plugins on top of kickstart: nvim-tree (file tree), harpoon (quick file marks),
-- treesitter-context (sticky function name), and the undo tree that ships with Neovim (nvim.undotree, no download).
-- Also: sessions per workspace (custom/session.lua), <leader>cb to close a buffer (mini.bufremove), and
-- file search / grep with the modem_proc/rf results first (custom/search.lua), and <M-j> / <M-k> to walk the
-- quickfix / location list.
-- The One Dark Pro colorscheme is set in init.lua (section 4), where kickstart sets its colorscheme.
-- nvim-tree also runs the Perforce add/delete from custom/perforce.lua, like VS Code's explorer does.

local function gh(repo) return 'https://github.com/' .. repo end

-- Settings
local TREE_SIDE = 'right' -- VS Code "workbench.sideBar.location": "right"
local TREE_WIDTH = 40
local HARPOON_SLOTS = 4 -- <leader>1 .. <leader>4

local perforce = require 'custom.perforce'
local session = require 'custom.session'

-- [[ Sessions: buffers / windows come back per workspace (custom/session.lua) ]]
session.setup()

-- [[ Telescope: find files / grep over the workspace, modem_proc/rf results first, then modem_proc, then the rest ]]
require('custom.search').setup()

-- [[ w / b / e stop inside snake_case and camelCase names (custom/subword_motion.lua) ]]
require('custom.subword_motion').setup()

-- [[ Quickfix / location list: <M-j> next entry, <M-k> previous entry (Alt + j / k) ]]
-- Uses the list you are working with: the location list (<leader>q) when its window is open, or the quickfix
-- list (references with grq, :copen) otherwise. Goes around at the ends of the list.

-- Move to the next (1) or previous (-1) entry of the list in use
local function step_through_list(direction)
  local current_window = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1]
  local use_location_list
  if current_window.quickfix == 1 then
    use_location_list = current_window.loclist == 1 -- cursor is inside the list window itself
  else
    local location_list_open = vim.fn.getloclist(0, { winid = 0 }).winid ~= 0
    local quickfix_open = vim.fn.getqflist({ winid = 0 }).winid ~= 0
    local location_list_filled = vim.fn.getloclist(0, { size = 0 }).size > 0
    use_location_list = location_list_open or (not quickfix_open and location_list_filled)
  end
  local size = use_location_list and vim.fn.getloclist(0, { size = 0 }).size or vim.fn.getqflist({ size = 0 }).size
  if size == 0 then return vim.notify('The list is empty', vim.log.levels.INFO) end
  local prefix = use_location_list and 'l' or 'c'
  local step_command = prefix .. (direction > 0 and 'next' or 'previous')
  local wrap_command = prefix .. (direction > 0 and 'first' or 'last')
  if not pcall(vim.cmd, step_command) then pcall(vim.cmd, wrap_command) end
  vim.cmd 'normal! zz'
end
vim.keymap.set('n', '<M-j>', function() step_through_list(1) end, { desc = 'Next entry in the quickfix / location list' })
vim.keymap.set('n', '<M-k>', function() step_through_list(-1) end, { desc = 'Previous entry in the quickfix / location list' })

-- [[ Auto-reload: files changed on disk by another program (an agent, p4 sync) show up in Neovim ]]
-- Neovim only looks at the disk on certain events, so check on the ones below. Buffers without unsaved changes
-- reload silently (custom/perforce.lua); a buffer with unsaved changes still asks.
vim.o.autoread = true
vim.api.nvim_create_autocmd({ 'FocusGained', 'BufEnter', 'CursorHold', 'CursorHoldI', 'TermLeave' }, {
  group = vim.api.nvim_create_augroup('custom-autoreload', { clear = true }),
  desc = 'Reload files changed on disk',
  callback = function()
    -- checktime is not allowed while typing a command
    if vim.fn.mode() ~= 'c' then vim.cmd 'silent! checktime' end
  end,
})
vim.api.nvim_create_autocmd('FileChangedShellPost', {
  group = 'custom-autoreload',
  desc = 'Tell the user a file was reloaded',
  callback = function(args) vim.notify('Reloaded (changed on disk): ' .. vim.fn.fnamemodify(args.file, ':t'), vim.log.levels.INFO) end,
})

-- [[ Close a buffer, keep the window layout (mini.bufremove, part of mini.nvim: no download) ]]
-- Asks first if the buffer has unsaved changes.
require('mini.bufremove').setup()
vim.keymap.set('n', '<leader>cb', function() require('mini.bufremove').delete(0, false) end, { desc = '[C]lose [b]uffer' })

-- Close every open buffer (<leader>cA). A buffer with unsaved changes asks first; answering Cancel keeps it.
local function close_all_buffers()
  for _, buffer_number in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buffer_number].buflisted then require('mini.bufremove').delete(buffer_number, false) end
  end
end
vim.keymap.set('n', '<leader>cA', close_all_buffers, { desc = '[C]lose [A]ll buffers' })

-- [[ nvim-tree: file tree ]]
-- netrw is turned off at the top of init.lua, as nvim-tree asks.
vim.pack.add { { src = gh 'nvim-tree/nvim-tree.lua', version = vim.version.range '1.*' } } -- stable releases only
require('nvim-tree').setup {
  view = { side = TREE_SIDE, width = TREE_WIDTH },
  update_focused_file = { enable = true }, -- show the current file in the tree
  git = { enable = false }, -- Perforce workspaces, not git; also faster on big trees
  renderer = { group_empty = true },
  filters = { dotfiles = false },
}
vim.keymap.set('n', '<leader>e', '<cmd>NvimTreeFindFileToggle<CR>', { desc = 'File tr[e]e (toggle)' })

-- Perforce: files created / deleted in the tree are added / deleted in p4 (VS Code addOnFileCreate / deleteOnFileDelete)
local tree_api = require 'nvim-tree.api'
tree_api.events.subscribe(tree_api.events.Event.FileCreated, function(data) perforce.add(data.fname) end)
tree_api.events.subscribe(tree_api.events.Event.FileRemoved, function(data) perforce.delete(data.fname) end)

-- [[ harpoon: mark a few files and jump between them ]]
vim.pack.add { { src = gh 'ThePrimeagen/harpoon', version = 'harpoon2' } }
local harpoon = require 'harpoon'
-- Harpoon's default: one list per current folder. Its paths are relative to that folder, so the key must
-- stay the folder itself (a workspace session restores the folder it was saved in).
harpoon:setup()
vim.keymap.set('n', '<leader>a', function() harpoon:list():add() end, { desc = 'Harpoon: [a]dd file' })
vim.keymap.set('n', '<leader>m', function() harpoon.ui:toggle_quick_menu(harpoon:list()) end, { desc = 'Harpoon: [m]enu' })
for slot = 1, HARPOON_SLOTS do
  vim.keymap.set('n', '<leader>' .. slot, function() harpoon:list():select(slot) end, { desc = 'Harpoon: file ' .. slot })
end
vim.keymap.set('n', '[m', function() harpoon:list():prev() end, { desc = 'Harpoon: previous file' })
vim.keymap.set('n', ']m', function() harpoon:list():next() end, { desc = 'Harpoon: next file' })

-- [[ treesitter-context: keep the current function / struct / if line at the top while scrolling ]]
vim.pack.add { { src = gh 'nvim-treesitter/nvim-treesitter-context', version = vim.version.range '1.*' } }
require('treesitter-context').setup { max_lines = 3, multiline_threshold = 1 }
vim.keymap.set('n', '<leader>tc', '<cmd>TSContext toggle<CR>', { desc = '[T]oggle treesitter [c]ontext' })
vim.keymap.set('n', '[x', function() require('treesitter-context').go_to_context(vim.v.count1) end, { desc = 'Jump up to the conte[x]t line' })

-- [[ Undo tree (built into Neovim 0.12+) ]]
vim.cmd.packadd 'nvim.undotree'
vim.keymap.set('n', '<leader>u', '<cmd>Undotree<CR>', { desc = '[U]ndo tree (toggle)' })
