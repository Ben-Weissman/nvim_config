-- Overview: Telescope file search (<leader>sf) and grep (<leader>sg) over the whole git repository.
-- Details: searches the repository (custom/git.lua) of the current file, else of the current folder; outside a
-- repository the current folder is searched. Only dotfiles (.gitignore, .clangd, ...) and the file types in
-- FILE_EXTENSIONS are searched, also inside hidden folders. The .git folder and files that .gitignore excludes
-- are left out. Uses fd (file search) and ripgrep (grep).

local M = {}

-- Settings
local FILE_EXTENSIONS = { 'c', 'cpp', 'cc', 'h', 'hpp', 'json', 'txt', 'md', 'sh', 'vim', 'py', 'xml' }

local git = require 'custom.git'

-- Repository root of the current file, else of the current folder; nil outside a repository
local function search_root() return git.workspace_root(vim.api.nvim_buf_get_name(0)) or git.workspace_root(vim.uv.cwd()) end

-- Picker title with the repository name, e.g. "Grep: my_project"
local function title(text, root) return root and text .. ': ' .. vim.fs.basename(root) or text end

-- Find files by name
function M.find_files()
  local root = search_root()
  local name_pattern = [[^\.|\.(]] .. table.concat(FILE_EXTENSIONS, '|') .. ')$' -- a dotfile, or one of the extensions
  local command = { 'fd', '--type', 'f', '--color', 'never', '--hidden', '--exclude', '.git', name_pattern }
  require('telescope.builtin').find_files { cwd = root, prompt_title = title('Find files', root), find_command = command }
end

-- Search text in files
function M.live_grep()
  local root = search_root()
  local globs = vim.tbl_map(function(extension) return '*.' .. extension end, FILE_EXTENSIONS)
  vim.list_extend(globs, { '.*', '!.git' }) -- dotfiles too, but not the .git folder (the last match wins)
  require('telescope.builtin').live_grep { cwd = root, prompt_title = title('Grep', root), glob_pattern = globs, additional_args = { '--hidden' } }
end

-- Keys: <leader>sf and <leader>sg
function M.setup()
  vim.keymap.set('n', '<leader>sf', M.find_files, { desc = '[S]earch [F]iles' })
  vim.keymap.set('n', '<leader>sg', M.live_grep, { desc = '[S]earch by [G]rep' })
end

return M
