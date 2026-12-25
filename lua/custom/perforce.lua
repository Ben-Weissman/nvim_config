-- Overview: Perforce helpers that copy the VS Code Perforce extension settings:
--   perforce.editOnFileSave     -> `p4 edit` at the first change of a read-only workspace file (see setup())
--   perforce.addOnFileCreate    -> `p4 add` after a new file of a workspace is saved for the first time
--   perforce.deleteOnFileDelete -> `p4 delete` when a file is deleted in nvim-tree (see custom/extras.lua)
-- It also keeps the "have" revision of each open file. That is the base for:
--   change signs in the sign column (mini.diff), :P4Diff, and "format only changed lines" (custom/format_changed.lua).
-- A file belongs to a workspace when a folder above it has the $P4CONFIG file (e.g. .p4config).

local M = {}

-- Settings
local P4_COMMAND = 'p4'
local P4_TIMEOUT_MS = 15000 -- edit/add/delete
local BASE_WAIT_MS = 10000 -- how long a save waits for the have revision if it is still loading
local P4_CONFIG_FILE = vim.env.P4CONFIG -- file name that marks a workspace root
-- p4 messages that mean "this file is not in the depot yet" (new file), not "p4 is broken"
local NOT_IN_DEPOT_PATTERNS = { 'no such file', 'not on client', 'not in client view', 'not under client' }

-- Per buffer: list of lines of the have revision ({} for a new file), false if unknown, nil if not loaded
local base_lines = {}
local base_loading = {}
-- Files we just opened with `p4 edit`: their mode/time changed on disk, but not their text
local just_opened_for_edit = {}

-- Show a message with a "p4" title.
local function notify(message, level) vim.notify('p4: ' .. message, level or vim.log.levels.INFO) end

-- Return the workspace root (folder with the P4CONFIG file) of a path, or nil.
function M.workspace_root(path)
  if not P4_CONFIG_FILE or P4_CONFIG_FILE == '' or not path or path == '' then return nil end
  if path:match '^%a+://' then return nil end -- not a real file (e.g. p4://, fugitive://)
  return vim.fs.root(path, P4_CONFIG_FILE)
end

-- Run p4 and wait for it. Returns { code, stdout, stderr }.
local function run_p4(args, cwd)
  local ok, job = pcall(vim.system, vim.list_extend({ P4_COMMAND }, args), { cwd = cwd, text = true })
  if not ok then return { code = -1, stdout = '', stderr = tostring(job) } end
  local result = job:wait(P4_TIMEOUT_MS)
  return { code = result.code, stdout = result.stdout or '', stderr = result.stderr or '' }
end

-- Short message from a p4 result, for notifications.
local function p4_output(result) return vim.trim(result.stderr ~= '' and result.stderr or result.stdout) end

-- Relative path for messages.
local function short_name(path) return vim.fn.fnamemodify(path, ':~:.') end

-- `p4 edit` a file (makes it writable). Returns true on success.
function M.edit(path)
  local root = M.workspace_root(path)
  if not root then return false end
  local result = run_p4({ 'edit', path }, root)
  local writable = vim.uv.fs_access(path, 'W')
  if result.code == 0 and writable then
    just_opened_for_edit[vim.fn.fnamemodify(path, ':p')] = true
    notify('opened for edit: ' .. short_name(path))
    return true
  end
  notify('edit failed for ' .. short_name(path) .. ': ' .. p4_output(result), vim.log.levels.ERROR)
  return false
end

-- `p4 add` a file. Returns true on success.
function M.add(path)
  local root = M.workspace_root(path)
  if not root then return false end
  local result = run_p4({ 'add', path }, root)
  local message = p4_output(result)
  if result.code == 0 and not message:match 'can.t add' and not message:match 'not in client view' then
    notify('opened for add: ' .. short_name(path))
    return true
  end
  notify('add failed for ' .. short_name(path) .. ': ' .. message, vim.log.levels.WARN)
  return false
end

-- Mark a deleted file in Perforce: revert if it was only added, otherwise `p4 delete`.
function M.delete(path)
  local root = M.workspace_root(path)
  if not root then return false end
  local action = vim.trim(run_p4({ '-ztag', '-F', '%action%', 'fstat', path }, root).stdout)
  local result
  if action == 'add' or action == 'move/add' then
    result = run_p4({ 'revert', '-k', path }, root) -- the file is already gone; just forget the add
  else
    if action ~= '' then run_p4({ 'revert', '-k', path }, root) end -- e.g. opened for edit
    result = run_p4({ 'delete', '-k', path }, root)
  end
  if result.code == 0 and not p4_output(result):match 'not on client' then
    notify((action == 'add' and 'add reverted: ' or 'opened for delete: ') .. short_name(path))
    return true
  end
  notify('delete failed for ' .. short_name(path) .. ': ' .. p4_output(result), vim.log.levels.WARN)
  return false
end

-- Split p4 print output into lines (without the last empty line).
local function to_lines(text)
  local lines = vim.split(text, '\n', { plain = true })
  if lines[#lines] == '' then table.remove(lines) end
  return lines
end

-- True when a p4 error message only says "not in the depot".
local function is_not_in_depot(message)
  message = message:lower()
  for _, pattern in ipairs(NOT_IN_DEPOT_PATTERNS) do
    if message:find(pattern, 1, true) then return true end
  end
  return false
end

-- Load the have revision of a buffer in the background, then call on_done(lines or false).
function M.load_base(buf, on_done)
  local path = vim.api.nvim_buf_get_name(buf)
  local root = M.workspace_root(path)
  if not root then return false end
  if base_loading[buf] then -- already loading: just wait for that result
    if on_done then table.insert(base_loading[buf], on_done) end
    return true
  end
  base_loading[buf] = { on_done }

  -- Store the result (back on the main loop) and report it to everyone waiting.
  local function finish(lines, error_message)
    vim.schedule(function()
      local waiting = base_loading[buf] or {}
      base_loading[buf] = nil
      if not vim.api.nvim_buf_is_valid(buf) then return end
      base_lines[buf] = lines
      if error_message then notify('cannot read the have revision of ' .. short_name(path) .. ': ' .. error_message, vim.log.levels.WARN) end
      for _, callback in ipairs(waiting) do
        callback(lines)
      end
    end)
  end

  local fstat_command = { P4_COMMAND, '-ztag', '-F', '%haveRev%|%action%', 'fstat', path }
  local ok = pcall(vim.system, fstat_command, { cwd = root, text = true }, function(fstat)
    local have_rev, action = (fstat.stdout or ''):match '^([^|\n]*)|([^\n]*)'
    local fstat_error = vim.trim(fstat.stderr or '')
    if action == 'add' or action == 'move/add' or action == 'branch' then return finish({}) end -- new file: all lines are changes
    if not have_rev or have_rev == '' then
      -- With -F, a file that is not in the depot gives an empty record and no error
      if (have_rev == '' and fstat_error == '') or is_not_in_depot(fstat_error) then return finish({}) end
      return finish(false, fstat_error ~= '' and fstat_error or 'no have revision')
    end
    vim.system({ P4_COMMAND, 'print', '-q', path .. '#have' }, { cwd = root, text = true }, function(print_result)
      local print_error = vim.trim(print_result.stderr or '')
      if print_result.code ~= 0 or print_error ~= '' then return finish(false, print_error) end
      finish(to_lines(print_result.stdout or ''))
    end)
  end)
  if not ok then
    base_loading[buf] = nil
    return false
  end
  return true
end

-- Return the have revision lines of a buffer ({} for a new file), or nil when unknown / not in a workspace.
-- Waits for a load that is still running (used on save).
function M.get_base(buf)
  if base_lines[buf] == nil and not base_loading[buf] then M.load_base(buf) end
  if base_loading[buf] then vim.wait(BASE_WAIT_MS, function() return not base_loading[buf] end, 50) end
  return base_lines[buf] or nil
end

-- Reload the have revision (after a sync, revert, ...) and update the change signs.
function M.refresh(buf)
  base_lines[buf] = nil
  M.load_base(buf, function(lines)
    if lines and package.loaded['mini.diff'] then pcall(MiniDiff.set_ref_text, buf, lines) end
  end)
end

-- Open the have revision in a split next to the file and turn on diff mode.
function M.diff_with_have()
  local buf = vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(buf)
  local lines = M.get_base(buf)
  if not lines then return notify('no have revision for ' .. short_name(path), vim.log.levels.WARN) end
  local filetype = vim.bo[buf].filetype
  vim.cmd.diffthis()
  vim.cmd 'leftabove vnew'
  local have_buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(have_buf, 0, -1, false, lines)
  vim.bo[have_buf].buftype = 'nofile'
  vim.bo[have_buf].bufhidden = 'wipe'
  vim.bo[have_buf].modifiable = false
  vim.bo[have_buf].filetype = filetype
  pcall(vim.api.nvim_buf_set_name, have_buf, 'p4://' .. short_name(path) .. '#have')
  vim.cmd.diffthis()
  -- q closes the have window and ends diff mode in the file window
  vim.keymap.set('n', 'q', function()
    vim.cmd 'close'
    vim.cmd 'diffoff!'
  end, { buffer = have_buf, desc = 'Close the p4 diff' })
end

-- mini.diff source: the reference text of a buffer is its have revision.
local function mini_diff_source()
  return {
    name = 'p4',
    attach = function(buf)
      return M.load_base(buf, function(lines)
        if lines then pcall(MiniDiff.set_ref_text, buf, lines) end
      end)
    end,
    detach = function(buf) base_lines[buf] = nil end,
  }
end

-- Autocommands, commands, keymaps and change signs.
function M.setup()
  local group = vim.api.nvim_create_augroup('custom-perforce', { clear = true })
  local files_that_were_new = {}

  -- editOnFileSave: workspace files are read-only until `p4 edit`, and Neovim refuses to save a read-only file
  -- before any "before save" hook runs. So `p4 edit` runs at the first change of the file instead
  -- (FileChangedRO is Neovim's event for exactly this). If p4 edit fails, the file stays read-only.
  vim.api.nvim_create_autocmd('FileChangedRO', {
    group = group,
    callback = function(args)
      local path = vim.fn.fnamemodify(args.match, ':p')
      if M.workspace_root(path) and not vim.uv.fs_access(path, 'W') and M.edit(path) then vim.bo[args.buf].readonly = false end
    end,
  })

  -- Safety net for `:w!` on a read-only workspace file: `p4 edit` it first.
  -- addOnFileCreate (part 1): remember files that do not exist yet.
  vim.api.nvim_create_autocmd('BufWritePre', {
    group = group,
    callback = function(args)
      local path = vim.fn.fnamemodify(args.match, ':p')
      if not M.workspace_root(path) then return end
      if not vim.uv.fs_stat(path) then
        files_that_were_new[path] = true
      elseif not vim.uv.fs_access(path, 'W') then
        M.edit(path)
      end
    end,
  })

  -- addOnFileCreate (part 2): after the first save of a new file, `p4 add` it.
  vim.api.nvim_create_autocmd('BufWritePost', {
    group = group,
    callback = function(args)
      local path = vim.fn.fnamemodify(args.match, ':p')
      just_opened_for_edit[path] = nil -- the save updated Neovim's copy of the file time
      if files_that_were_new[path] then
        files_that_were_new[path] = nil
        M.add(path)
      end
    end,
  })

  -- `p4 edit` changes the file's mode/time on disk. Do not ask "file has changed, reload?" for that one change;
  -- A file changed by another program (an agent, p4 sync): reload it silently when the buffer has no unsaved
  -- changes, so a later :wa never saves an old copy. If the buffer also has unsaved changes, Neovim asks.
  vim.api.nvim_create_autocmd('FileChangedShell', {
    group = group,
    callback = function(args)
      local path = vim.fn.fnamemodify(args.match, ':p')
      if just_opened_for_edit[path] then
        just_opened_for_edit[path] = nil
        vim.v.fcs_choice = ''
      elseif not vim.bo[args.buf].modified then
        vim.v.fcs_choice = 'reload'
      else
        vim.v.fcs_choice = 'ask'
      end
    end,
  })

  -- The file changed on disk (p4 sync / revert in P4V): reload its have revision.
  vim.api.nvim_create_autocmd('FileChangedShellPost', { group = group, callback = function(args) M.refresh(args.buf) end })
  vim.api.nvim_create_autocmd('BufWipeout', {
    group = group,
    callback = function(args)
      base_lines[args.buf] = nil
      base_loading[args.buf] = nil
    end,
  })

  vim.api.nvim_create_user_command('P4Edit', function() M.edit(vim.fn.expand '%:p') end, { desc = 'p4 edit the current file' })
  vim.api.nvim_create_user_command('P4Add', function() M.add(vim.fn.expand '%:p') end, { desc = 'p4 add the current file' })
  vim.api.nvim_create_user_command('P4Diff', M.diff_with_have, { desc = 'Diff the current file against its have revision' })
  vim.api.nvim_create_user_command('P4Refresh', function() M.refresh(vim.api.nvim_get_current_buf()) end, { desc = 'Reload the have revision' })

  vim.keymap.set('n', '<leader>pd', M.diff_with_have, { desc = '[P]erforce [d]iff against have revision' })
  vim.keymap.set('n', '<leader>pe', '<cmd>P4Edit<CR>', { desc = '[P]erforce [e]dit (check out)' })
  vim.keymap.set('n', '<leader>pa', '<cmd>P4Add<CR>', { desc = '[P]erforce [a]dd' })

  -- Change signs against the have revision (mini.diff is part of mini.nvim)
  require('mini.diff').setup {
    source = mini_diff_source(),
    view = { style = 'sign', signs = { add = '+', change = '~', delete = '_' } },
    mappings = { apply = '', reset = 'gH', textobject = '', goto_first = '[H', goto_prev = '[h', goto_next = ']h', goto_last = ']H' },
  }
  vim.keymap.set('n', '<leader>po', function() MiniDiff.toggle_overlay(0) end, { desc = '[P]erforce [o]verlay of changes (toggle)' })
end

return M
