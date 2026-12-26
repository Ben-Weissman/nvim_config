-- Overview: one session per workspace. Quit Neovim, start it again in the same workspace, and the open
-- buffers, windows, tabs and cursor positions come back. Another workspace has its own session.
-- Details: "workspace" = the git repository root of the folder Neovim was
-- started in, or that folder itself outside a repository. Only when Neovim is started without file names
-- (`nvim`, not `nvim file.c`), so a quick `nvim file.c` does not replace the workspace session.
-- Sessions are Vim's own `:mksession` files (a few KB) in ~/.local/state/nvim/sessions/, so nothing is added to
-- the repository.
-- Unsaved text is not part of a session.

local M = {}

-- Settings
local SESSION_DIR = vim.fn.stdpath 'state' .. '/sessions'
local SESSION_OPTIONS = 'buffers,curdir,folds,tabpages,winsize' -- no help, terminal or empty windows

local git = require 'custom.git'

local session_key = nil -- workspace root (or start folder), set at start
local session_active = false -- true when started without file names (and not from stdin)
local read_from_stdin = false

-- Workspace key of the start folder: the git repository root, or the folder itself
function M.workspace_key()
  if not session_key then
    local start_dir = vim.uv.cwd()
    session_key = git.workspace_root(start_dir) or start_dir
  end
  return session_key
end

-- Session file, e.g. ~/.local/state/nvim/sessions/%home%me%some_folder.vim
function M.session_file() return SESSION_DIR .. '/' .. M.workspace_key():gsub('/', '%%') .. '.vim' end

-- Close windows that should not be in a session (file tree, undo tree, quickfix, ...)
local function close_special_windows()
  pcall(function() require('nvim-tree.api').tree.close() end)
  for _, window in ipairs(vim.api.nvim_list_wins()) do
    local buffer = vim.api.nvim_win_get_buf(window)
    local is_float = vim.api.nvim_win_get_config(window).relative ~= ''
    if is_float or vim.bo[buffer].buftype ~= '' then pcall(vim.api.nvim_win_close, window, true) end
  end
end

-- Save the session of this workspace
function M.save()
  vim.fn.mkdir(SESSION_DIR, 'p')
  close_special_windows()
  local saved_options = vim.o.sessionoptions
  vim.o.sessionoptions = SESSION_OPTIONS
  local ok, err = pcall(vim.cmd.mksession, { vim.fn.fnameescape(M.session_file()), bang = true })
  vim.o.sessionoptions = saved_options
  if not ok then vim.notify('Session not saved: ' .. tostring(err), vim.log.levels.WARN) end
end

-- Make every window use this folder (the session may have been saved in another one, e.g. build/)
local function use_folder(folder)
  for _, window in ipairs(vim.api.nvim_list_wins()) do
    vim.api.nvim_win_call(window, function() vim.cmd.cd(vim.fn.fnameescape(folder)) end)
  end
  vim.cmd.cd(vim.fn.fnameescape(folder))
end

-- Close restored buffers whose file was moved or deleted since the session was saved
local function close_missing_files()
  for _, buffer in ipairs(vim.api.nvim_list_bufs()) do
    local path = vim.api.nvim_buf_get_name(buffer)
    local is_file = vim.bo[buffer].buflisted and vim.bo[buffer].buftype == '' and path ~= '' and not path:match '^%a[%w+.-]*://'
    if is_file and not vim.bo[buffer].modified and not vim.uv.fs_stat(path) then require('mini.bufremove').delete(buffer, false) end
  end
end

-- Load the session of this workspace, if there is one. The current folder stays the one Neovim was started in.
function M.load()
  local file = M.session_file()
  if vim.fn.filereadable(file) == 0 then return end
  local start_dir = vim.uv.cwd()
  local ok, err = pcall(vim.cmd.source, vim.fn.fnameescape(file))
  if not ok then vim.notify('Session not loaded: ' .. tostring(err), vim.log.levels.WARN) end
  use_folder(start_dir)
  close_missing_files()
end

-- State, for tests and :lua print(vim.inspect(require('custom.session').state()))
function M.state() return { active = session_active, stdin = read_from_stdin, file = M.session_file() } end

function M.setup()
  local group = vim.api.nvim_create_augroup('custom-session', { clear = true })
  vim.api.nvim_create_autocmd('StdinReadPre', { group = group, callback = function() read_from_stdin = true end })
  vim.api.nvim_create_autocmd('VimEnter', {
    group = group,
    nested = true, -- so the restored buffers get their filetype, LSP, git signs, ...
    callback = function()
      session_active = vim.fn.argc() == 0 and not read_from_stdin
      M.workspace_key()
      if session_active then M.load() end
    end,
  })
  vim.api.nvim_create_autocmd('VimLeavePre', {
    group = group,
    callback = function()
      if session_active then M.save() end
    end,
  })
end

return M
