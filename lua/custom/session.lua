-- Overview: one session per workspace. Quit Neovim, start it again in the same workspace, and the open
-- buffers, windows, tabs and cursor positions come back. Another workspace has its own session.
-- Details: "workspace" = the Perforce workspace root (folder with $P4CONFIG) of the folder Neovim was
-- started in, or that folder itself outside a workspace. Only when Neovim is started without file names
-- (`nvim`, not `nvim file.c`), so a quick `nvim file.c` does not replace the workspace session.
-- Sessions are Vim's own `:mksession` files (a few KB). In a workspace: <workspace>/nvim_session/session.vim
-- (keeps the small home folder free). Outside a workspace: ~/.local/state/nvim/sessions/.
-- Unsaved text is not part of a session.

local M = {}

-- Settings
local WORKSPACE_SESSION_DIR = 'nvim_session' -- folder in the workspace root
local WORKSPACE_SESSION_FILE = 'session.vim'
local FALLBACK_SESSION_DIR = vim.fn.stdpath 'state' .. '/sessions' -- outside a workspace
local SESSION_OPTIONS = 'buffers,curdir,folds,tabpages,winsize' -- no help, terminal or empty windows

local perforce = require 'custom.perforce'

local session_key = nil -- workspace root (or start folder), set at start
local in_workspace = false
local session_active = false -- true when started without file names (and not from stdin)
local read_from_stdin = false

-- Workspace key of the start folder: the Perforce workspace root, or the folder itself
function M.workspace_key()
  if not session_key then
    local start_dir = vim.uv.cwd()
    local root = perforce.workspace_root(start_dir)
    in_workspace = root ~= nil
    session_key = root or start_dir
  end
  return session_key
end

-- Folder of the session file
local function session_dir()
  local key = M.workspace_key()
  if in_workspace then return key .. '/' .. WORKSPACE_SESSION_DIR end
  return FALLBACK_SESSION_DIR
end

-- Session file, e.g. <workspace root>/nvim_session/session.vim,
-- or ~/.local/state/nvim/sessions/%home%me%some_folder.vim outside a workspace
function M.session_file()
  local key = M.workspace_key()
  if in_workspace then return session_dir() .. '/' .. WORKSPACE_SESSION_FILE end
  return session_dir() .. '/' .. key:gsub('/', '%%') .. '.vim'
end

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
  vim.fn.mkdir(session_dir(), 'p')
  close_special_windows()
  local saved_options = vim.o.sessionoptions
  vim.o.sessionoptions = SESSION_OPTIONS
  local ok, err = pcall(vim.cmd.mksession, { vim.fn.fnameescape(M.session_file()), bang = true })
  vim.o.sessionoptions = saved_options
  if not ok then vim.notify('Session not saved: ' .. tostring(err), vim.log.levels.WARN) end
end

-- Load the session of this workspace, if there is one
function M.load()
  local file = M.session_file()
  if vim.fn.filereadable(file) == 0 then return end
  local ok, err = pcall(vim.cmd.source, vim.fn.fnameescape(file))
  if not ok then vim.notify('Session not loaded: ' .. tostring(err), vim.log.levels.WARN) end
end

-- State, for tests and :lua print(vim.inspect(require('custom.session').state()))
function M.state() return { active = session_active, stdin = read_from_stdin, file = M.session_file() } end

function M.setup()
  local group = vim.api.nvim_create_augroup('custom-session', { clear = true })
  vim.api.nvim_create_autocmd('StdinReadPre', { group = group, callback = function() read_from_stdin = true end })
  vim.api.nvim_create_autocmd('VimEnter', {
    group = group,
    nested = true, -- so the restored buffers get their filetype, LSP, Perforce hooks, ...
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
