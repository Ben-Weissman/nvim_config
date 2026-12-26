-- Overview: git helpers for the other custom modules, plus the <leader>g keys.
--   workspace_root() -> top folder of the git repository (sessions, search)
--   get_base()       -> the file as it is in the last commit (HEAD): the base for "format only changed lines"
--                       (custom/format_changed.lua) and :GitDiff
-- Change signs, staging, blame and hunk keys come from gitsigns (init.lua, section 4).
-- Nothing is staged automatically: a new file stays untracked until you stage it (<leader>ga, or <leader>gA for all).

local M = {}

-- Settings
local GIT_COMMAND = 'git'
local GIT_TIMEOUT_MS = 3000
local GIT_COMMIT_TIMEOUT_MS = 60000 -- commit hooks can be slow
local GIT_FATAL = 128 -- exit code of git for "not in HEAD", "no commit yet", "not a repository", ...

-- Show a message with a "git" title.
local function notify(message, level) vim.notify('git: ' .. message, level or vim.log.levels.INFO) end

-- Relative path for messages.
local function short_name(path) return vim.fn.fnamemodify(path, ':~:.') end

-- Return the repository root of a path, or nil. (.git is a file, not a folder, in worktrees and submodules.)
function M.workspace_root(path)
  if not path or path == '' then return nil end
  if path:match '^%a+://' then return nil end -- not a real file (e.g. gitsigns://)
  return vim.fs.root(path, '.git')
end

-- Run git and wait for it. Returns { code, stdout, stderr }.
local function run_git(args, cwd, timeout)
  local ok, job = pcall(vim.system, vim.list_extend({ GIT_COMMAND }, args), { cwd = cwd, text = true })
  if not ok then return { code = -1, stdout = '', stderr = tostring(job) } end
  local result = job:wait(timeout or GIT_TIMEOUT_MS)
  return { code = result.code, stdout = result.stdout or '', stderr = result.stderr or '' }
end

-- Split git output into lines (without the last empty line).
local function to_lines(text)
  local lines = vim.split(text, '\n', { plain = true })
  if lines[#lines] == '' then table.remove(lines) end
  return lines
end

-- Return the lines of a buffer's file in the last commit, {} for a new file, or nil when unknown
-- (outside a repository, ignored by .gitignore, or git failed).
-- Always asks git (a few ms), so it is right after a commit, checkout or rebase in another terminal.
function M.get_base(buf)
  local path = vim.api.nvim_buf_get_name(buf)
  if vim.bo[buf].buftype ~= '' or not M.workspace_root(path) then return nil end
  path = vim.uv.fs_realpath(path) or path -- git stores a symlink as its target path, not as the text
  local folder, name = vim.fs.dirname(path), vim.fs.basename(path)
  if vim.fn.isdirectory(folder) == 0 then return nil end

  local show = run_git({ 'show', 'HEAD:./' .. name }, folder)
  if show.code == 0 then return to_lines(show.stdout) end
  if show.code ~= GIT_FATAL then return nil end
  -- Not in HEAD. check-ignore: 1 = a normal new file, 0 = ignored, 128 = git does not work here
  if run_git({ 'check-ignore', '-q', '--', name }, folder).code == 1 then return {} end
  return nil
end

-- Open the last committed version in a split next to the file and turn on diff mode.
function M.diff_with_head()
  local buf = vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(buf)
  local lines = M.get_base(buf)
  if not lines then return notify('no committed version of ' .. short_name(path), vim.log.levels.WARN) end
  local filetype = vim.bo[buf].filetype
  vim.cmd.diffthis()
  vim.cmd 'leftabove vnew'
  local head_buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(head_buf, 0, -1, false, lines)
  vim.bo[head_buf].buftype = 'nofile'
  vim.bo[head_buf].bufhidden = 'wipe'
  vim.bo[head_buf].modifiable = false
  vim.bo[head_buf].filetype = filetype
  pcall(vim.api.nvim_buf_set_name, head_buf, 'git://' .. short_name(path) .. '#HEAD')
  vim.cmd.diffthis()
  -- q closes the HEAD window and ends diff mode in the file window
  vim.keymap.set('n', 'q', function()
    vim.cmd 'close'
    vim.cmd 'diffoff!'
  end, { buffer = head_buf, desc = 'Close the git diff' })
end

-- Stage the current file, as it is on disk (`git add`; works for new files too).
function M.stage_file()
  local path = vim.api.nvim_buf_get_name(0)
  if not M.workspace_root(path) then return notify('not in a git repository', vim.log.levels.WARN) end
  if vim.bo.modified then return notify('save the file first', vim.log.levels.WARN) end
  local result = run_git({ 'add', '--', vim.fs.basename(path) }, vim.fs.dirname(path))
  if result.code ~= 0 then return notify('add failed for ' .. short_name(path) .. ': ' .. vim.trim(result.stderr), vim.log.levels.ERROR) end
  notify('staged: ' .. short_name(path))
end

-- Repository of the current file, else of the current folder.
local function current_root() return M.workspace_root(vim.api.nvim_buf_get_name(0)) or M.workspace_root(vim.uv.cwd()) end

-- Stage every change in the repository (new, changed and deleted files), like `git add .` at its root.
function M.stage_all()
  local root = current_root()
  if not root then return notify('not in a git repository', vim.log.levels.WARN) end
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].buflisted and vim.bo[buf].modified then return notify('save your files first (:wa)', vim.log.levels.WARN) end
  end
  local result = run_git({ 'add', '--all' }, root)
  if result.code ~= 0 then return notify('add failed: ' .. vim.trim(result.stderr), vim.log.levels.ERROR) end
  local staged = to_lines(run_git({ 'diff', '--cached', '--name-only' }, root).stdout)
  notify(#staged .. ' file(s) staged')
end

-- Ask for a message and commit what is staged. An empty message or Esc cancels.
function M.commit()
  local root = current_root()
  if not root then return notify('not in a git repository', vim.log.levels.WARN) end
  if run_git({ 'diff', '--cached', '--quiet' }, root).code == 0 then return notify('nothing staged to commit', vim.log.levels.WARN) end
  vim.ui.input({ prompt = 'Commit message: ' }, function(message)
    if not message or vim.trim(message) == '' then return notify 'commit cancelled' end
    local result = run_git({ 'commit', '-m', message }, root, GIT_COMMIT_TIMEOUT_MS)
    if result.code ~= 0 then return notify('commit failed: ' .. vim.trim(result.stderr .. result.stdout), vim.log.levels.ERROR) end
    notify(to_lines(result.stdout)[1] or 'committed')
  end)
end

-- Telescope git picker for the repository of the current file (else of the current folder).
local function git_picker(name)
  return function()
    local root = current_root()
    if not root then return notify('not in a git repository', vim.log.levels.WARN) end
    require('telescope.builtin')[name] { cwd = root }
  end
end

-- Commands and keymaps.
function M.setup()
  vim.api.nvim_create_user_command('GitDiff', M.diff_with_head, { desc = 'Diff the current file against the last commit' })
  vim.api.nvim_create_user_command('GitAdd', M.stage_file, { desc = 'git add the current file' })

  vim.keymap.set('n', '<leader>gd', M.diff_with_head, { desc = '[G]it [d]iff against the last commit' })
  vim.keymap.set('n', '<leader>ga', M.stage_file, { desc = '[G]it [a]dd (stage) this file' })
  vim.keymap.set('n', '<leader>gA', M.stage_all, { desc = '[G]it add [A]ll (whole repository)' })
  vim.keymap.set('n', '<leader>gC', M.commit, { desc = '[G]it [C]ommit staged changes' })
  vim.keymap.set('n', '<leader>gs', git_picker 'git_status', { desc = '[G]it [s]tatus' })
  vim.keymap.set('n', '<leader>gc', git_picker 'git_commits', { desc = '[G]it [c]ommits' })
  vim.keymap.set('n', '<leader>gf', git_picker 'git_bcommits', { desc = '[G]it commits of this [f]ile' })
  vim.keymap.set('n', '<leader>gb', git_picker 'git_branches', { desc = '[G]it [b]ranches' })
end

return M
