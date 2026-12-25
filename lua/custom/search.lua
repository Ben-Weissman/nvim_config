-- Overview: Telescope file search (<leader>sf) and grep (<leader>sg) over the whole workspace, with the
-- results from modem_proc/rf first, then the rest of modem_proc, then the rest of the workspace.
-- Details: one search, no keys to press. The folders are read in that order (rf results show up first), and
-- file search results stay grouped by folder: an rf match is always above a modem_proc match, so when rf has
-- no match, the modem_proc matches are on top, and so on ("widens" by itself). Inside a group Telescope's
-- normal ranking is used. Grep results keep the order they are found in (rf first).
-- Workspace = Perforce workspace root (custom/perforce.lua) of the current file, else of the current folder.
-- Folders of SEARCH_LEVELS that do not exist are skipped; outside a workspace the current folder is searched.
-- Only the file types in FILE_EXTENSIONS are searched. Hidden files and the session folder (nvim_session,
-- its session.vim would match *.vim) are left out. Uses fd (file search), ripgrep (grep) and sh.

local M = {}

-- Settings
-- Folders searched first, narrowest first, relative to the workspace root. The rest of the root comes last.
local SEARCH_LEVELS = { 'modem_proc/rf', 'modem_proc' }
local FILE_EXTENSIONS = { 'c', 'cpp', 'cc', 'h', 'hpp', 'json', 'txt', 'md', 'sh', 'vim', 'py', 'xml' }
local EXCLUDED_FOLDERS = { 'nvim_session' }
local GROUP_GAP = 100 -- added to the score per level; bigger than any Telescope score, so groups never mix

local perforce = require 'custom.perforce'

-- Workspace root and its search levels that exist, e.g. { 'modem_proc/rf', 'modem_proc' }; nil outside a workspace
local function workspace_levels()
  local root = perforce.workspace_root(vim.api.nvim_buf_get_name(0)) or perforce.workspace_root(vim.uv.cwd())
  if not root then return nil, {} end
  local levels = {}
  for _, level in ipairs(SEARCH_LEVELS) do
    if vim.fn.isdirectory(root .. '/' .. level) == 1 then table.insert(levels, level) end
  end
  return root, levels
end

-- Shell command that runs `command_start <path>` for each level, narrowest first, and drops the lines of the
-- narrower level from the next one (so each file comes once). path_prefix is how the tool prints a path.
local function levels_shell_script(command_start, levels, root_path, root_prefix)
  local parts = {}
  local previous = nil
  for _, level in ipairs(levels) do
    local part = command_start .. ' ' .. vim.fn.shellescape(level)
    if previous then part = part .. " | grep --line-buffered -v '^" .. previous .. "/'" end
    table.insert(parts, part)
    previous = level
  end
  local last = command_start .. root_path
  if previous then last = last .. " | grep --line-buffered -v '^" .. root_prefix .. previous .. "/'" end
  table.insert(parts, last)
  return table.concat(parts, '; ')
end

-- fd options: files with one of the extensions, no hidden files, no excluded folders
local function fd_options()
  local options = { '--type', 'f', '--color', 'never' }
  for _, folder in ipairs(EXCLUDED_FOLDERS) do vim.list_extend(options, { '--exclude', folder }) end
  for _, extension in ipairs(FILE_EXTENSIONS) do vim.list_extend(options, { '--extension', extension }) end
  return options
end

-- ripgrep globs: the same file types, without the excluded folders
local function grep_globs()
  local globs = {}
  for _, extension in ipairs(FILE_EXTENSIONS) do table.insert(globs, '*.' .. extension) end
  for _, folder in ipairs(EXCLUDED_FOLDERS) do table.insert(globs, '!**/' .. folder .. '/**') end
  return globs
end

-- Level of a result path (0 = narrowest folder, #levels = rest of the workspace)
local function level_of(path, levels)
  path = path:gsub('^%./', '')
  for index, level in ipairs(levels) do
    if path:sub(1, #level + 1) == level .. '/' then return index - 1 end
  end
  return #levels
end

-- Telescope's file sorter, with GROUP_GAP added per level, so narrower folders always rank first
local function grouped_sorter(options, levels)
  local sorter = require('telescope.config').values.file_sorter(options)
  local base_scoring = sorter.scoring_function
  sorter.scoring_function = function(self, prompt, line, entry, ...)
    local score = base_scoring(self, prompt, line, entry, ...)
    if score < 0 then return score end -- no match
    return score + GROUP_GAP * level_of(line, levels)
  end
  return sorter
end

-- Find files: rf first, then modem_proc, then the workspace
function M.find_files()
  local builtin = require 'telescope.builtin'
  local root, levels = workspace_levels()
  local fd = 'fd ' .. table.concat(vim.tbl_map(vim.fn.shellescape, fd_options()), ' ') .. ' . '
  if not root then
    builtin.find_files { prompt_title = 'Find files', find_command = vim.list_extend({ 'fd' }, fd_options()) }
    return
  end
  local options = {
    cwd = root,
    prompt_title = 'Find files: ' .. (#levels > 0 and table.concat(levels, ', ') .. ' first' or vim.fn.fnamemodify(root, ':t')),
    find_command = { 'sh', '-c', levels_shell_script(fd, levels, '', '') },
  }
  options.sorter = grouped_sorter(options, levels)
  builtin.find_files(options)
end

-- Grep: rf hits first, then modem_proc, then the workspace
function M.live_grep()
  local builtin = require 'telescope.builtin'
  local root, levels = workspace_levels()
  if not root then
    builtin.live_grep { prompt_title = 'Grep', glob_pattern = grep_globs() }
    return
  end
  -- Telescope appends "<globs> -- <typed text>" to this command; the script passes it on with "$@".
  -- The root level uses "." (a plain rg in a pipe would read stdin) and prints "./path".
  local rg_defaults = vim.list_slice(require('telescope.config').values.vimgrep_arguments, 2)
  local script = levels_shell_script('rg "$@"', levels, ' .', './')
  builtin.live_grep {
    cwd = root,
    prompt_title = 'Grep: ' .. (#levels > 0 and table.concat(levels, ', ') .. ' first' or vim.fn.fnamemodify(root, ':t')),
    vimgrep_arguments = vim.list_extend({ 'sh', '-c', script, 'sh' }, rg_defaults),
    glob_pattern = grep_globs(),
  }
end

-- Keys: <leader>sf and <leader>sg
function M.setup()
  vim.keymap.set('n', '<leader>sf', M.find_files, { desc = '[S]earch [F]iles (rf first)' })
  vim.keymap.set('n', '<leader>sg', M.live_grep, { desc = '[S]earch by [G]rep (rf first)' })
end

return M
