-- Overview: clang-format for C/C++ like VS Code with xaver.clang-format:
--   on save   -> format only the changed lines ("editor.formatOnSaveMode": "modifications")
--   on paste  -> format the pasted lines ("editor.formatOnPaste": true)
--   <leader>f -> format only the changed lines (same as on save), or the selection in visual mode
-- "Changed lines" = lines that differ from the Perforce have revision (custom/perforce.lua).
-- A new file (not in the depot yet) counts as all changed. Outside a workspace nothing is formatted on save.

local M = {}

-- Settings
-- $NVIM_CLANG_FORMAT = path of clang-format (like VS Code "clang-format.executable"); without it: the one in PATH
local CLANG_FORMAT_PATH = vim.env.NVIM_CLANG_FORMAT or 'clang-format'
local FORMAT_FILETYPES = { c = true, cpp = true }
local FORMAT_TIMEOUT_MS = 3000
-- Copied from the VS Code user setting "clang-format.style"
local CLANG_FORMAT_STYLE = table.concat({
  '{ BasedOnStyle: LLVM, IndentWidth: 4, UseTab: Never, ColumnLimit: 150, AlignConsecutiveMacros: Consecutive,',
  'BreakStringLiterals: false, ReflowComments: false, BreakBeforeBraces: Custom,',
  'BraceWrapping: { AfterClass: true, AfterControlStatement: Always, AfterEnum: true, AfterFunction: true,',
  'AfterNamespace: true, AfterStruct: true, AfterUnion: true, AfterExternBlock: true, BeforeCatch: true,',
  'BeforeElse: true, BeforeLambdaBody: true, BeforeWhile: true, SplitEmptyFunction: false,',
  'SplitEmptyRecord: false, SplitEmptyNamespace: false },',
  'AllowShortIfStatementsOnASingleLine: Never, AllowShortLoopsOnASingleLine: false,',
  'AllowShortCaseLabelsOnASingleLine: false, AllowShortBlocksOnASingleLine: Never,',
  'AllowShortFunctionsOnASingleLine: None, PointerAlignment: Left, ReferenceAlignment: Left,',
  'IndentCaseLabels: false, AccessModifierOffset: -4, AlignAfterOpenBracket: Align,',
  'AlignTrailingComments: true, SortIncludes: Never, IndentPPDirectives: None, NamespaceIndentation: None }',
}, ' ')

local perforce = require 'custom.perforce'

-- Path of clang-format: $NVIM_CLANG_FORMAT, else the first one in PATH.
local function clang_format_command() return vim.fn.executable(CLANG_FORMAT_PATH) == 1 and CLANG_FORMAT_PATH or 'clang-format' end

-- Return the changed line ranges { {first, last}, ... } of a buffer, or nil if the base is unknown.
function M.changed_ranges(buf)
  local base = perforce.get_base(buf)
  if not base then return nil end
  local current = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  if #base == 0 then return #current > 0 and { { 1, #current } } or {} end

  local diff = vim.text and vim.text.diff or vim.diff
  local hunks = diff(table.concat(base, '\n') .. '\n', table.concat(current, '\n') .. '\n', { result_type = 'indices', algorithm = 'histogram' })
  local ranges = {}
  for _, hunk in ipairs(hunks) do
    local first_new_line, new_line_count = hunk[3], hunk[4]
    if new_line_count > 0 then table.insert(ranges, { first_new_line, first_new_line + new_line_count - 1 }) end -- pure deletions have no line to format
  end
  return ranges
end

-- Arguments common to every clang-format call.
local function base_args(ctx) return { '--style=' .. CLANG_FORMAT_STYLE, '--assume-filename=' .. ctx.filename } end

-- Add one --lines=first:last per range.
local function add_line_args(args, ranges)
  for _, range in ipairs(ranges) do
    table.insert(args, ('--lines=%d:%d'):format(range[1], range[2]))
  end
  return args
end

-- Format lines first..last of a buffer right now (used after paste).
function M.format_lines(buf, first, last)
  require('conform').format { bufnr = buf, formatters = { 'clang_format_style' }, lsp_format = 'never', timeout_ms = FORMAT_TIMEOUT_MS, range = { start = { first, 0 }, ['end'] = { last, 0 } } }
end

-- Paste like p/P, then format the pasted lines (C/C++ buffers only).
local function paste_and_format(key)
  return function()
    local paste = '"' .. vim.v.register .. vim.v.count1 .. key
    vim.cmd.normal { paste, bang = true }
    local buf = vim.api.nvim_get_current_buf()
    local first, last = vim.fn.line "'[", vim.fn.line "']"
    if first > 0 and last >= first then
      pcall(vim.cmd.undojoin) -- one undo step for paste + format
      M.format_lines(buf, first, last)
    end
  end
end

-- Register the formatters with conform, set C/C++ indentation, and map paste.
function M.setup()
  local conform = require 'conform'

  -- Whole file, or the visual selection when conform passes a range.
  conform.formatters.clang_format_style = {
    command = clang_format_command,
    stdin = true,
    args = function(_, ctx) return base_args(ctx) end,
    range_args = function(_, ctx) return add_line_args(base_args(ctx), { { ctx.range.start[1], ctx.range['end'][1] } }) end,
  }

  -- Only the lines that differ from the Perforce have revision.
  conform.formatters.clang_format_changed = {
    command = clang_format_command,
    stdin = true,
    condition = function(_, ctx)
      local ranges = M.changed_ranges(ctx.buf)
      return ranges ~= nil and #ranges > 0
    end,
    args = function(_, ctx) return add_line_args(base_args(ctx), M.changed_ranges(ctx.buf) or {}) end,
  }

  local group = vim.api.nvim_create_augroup('custom-format-changed', { clear = true })
  vim.api.nvim_create_autocmd('FileType', {
    group = group,
    pattern = vim.tbl_keys(FORMAT_FILETYPES),
    callback = function(args)
      -- Same as the VS Code [cpp] block: 4 spaces, no tabs, no indent detection (guess-indent skips c/cpp)
      vim.bo[args.buf].tabstop = 4
      vim.bo[args.buf].shiftwidth = 4
      vim.bo[args.buf].softtabstop = 4
      vim.bo[args.buf].expandtab = true
      vim.keymap.set('n', 'p', paste_and_format 'p', { buffer = args.buf, desc = 'Paste after and format it' })
      vim.keymap.set('n', 'P', paste_and_format 'P', { buffer = args.buf, desc = 'Paste before and format it' })
    end,
  })
end

-- conform format_on_save options for a buffer (nil = do not format).
function M.format_on_save(buf)
  if not FORMAT_FILETYPES[vim.bo[buf].filetype] then return nil end
  return { formatters = { 'clang_format_changed' }, lsp_format = 'never', timeout_ms = FORMAT_TIMEOUT_MS }
end

-- <leader>f for C/C++: the selection in visual mode; otherwise only the lines changed against the Perforce have
-- revision (the whole file when that revision is unknown, e.g. outside a workspace). Conform defaults for other files.
function M.format_buffer()
  if FORMAT_FILETYPES[vim.bo.filetype] then
    local in_visual_mode = vim.fn.mode():match '[vV\22]' ~= nil
    local changed_ranges = M.changed_ranges(vim.api.nvim_get_current_buf())
    if not in_visual_mode and changed_ranges and #changed_ranges == 0 then return vim.notify('No changed lines to format', vim.log.levels.INFO) end
    local formatter = (not in_visual_mode and changed_ranges) and 'clang_format_changed' or 'clang_format_style'
    require('conform').format { async = true, formatters = { formatter }, lsp_format = 'never' }
  else
    require('conform').format { async = true }
  end
end

return M
