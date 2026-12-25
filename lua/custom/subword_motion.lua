-- Overview: w / b / e move by "sub-words": they stop inside snake_case and camelCase names.
--   my_variable_name  -> stops at my, variable, name
--   getHTTPResponseId -> stops at get, HTTP, Response, Id
-- Details: normal, visual and operator-pending mode (dw, cw, de, yb ...). Symbols such as ( ) -> ; are a stop of their own,
-- like the normal w. W / B / E keep the original whole-word behaviour. No plugin: plain Lua, nothing to download.

local M = {}

-- Settings: Vim regular expressions (very magic) that match one position each.
-- The match start is the cursor position a motion stops at.
local WORD_START_PATTERNS = {
  [=[\v(^|[^[:alnum:]])\zs[[:alnum:]]]=], -- first letter or digit after an underscore, a symbol or the line start
  [=[\v[[:lower:][:digit:]]\zs[[:upper:]]]=], -- fooBar: the B
  [=[\v[[:upper:]]\zs[[:upper:]][[:lower:]]]=], -- HTTPServer: the S
  [=[\v(^|[[:alnum:]_[:space:]])\zs[^[:alnum:]_[:space:]]]=], -- the first symbol of a group of symbols
  [=[\v^$]=], -- an empty line (like the normal w)
}
local WORD_END_PATTERNS = {
  [=[\v[[:alnum:]]\ze([^[:alnum:]]|$)]=], -- last letter or digit before an underscore, a symbol or the line end
  [=[\v[[:lower:][:digit:]]\ze[[:upper:]]]=], -- fooBar: the o
  [=[\v[[:upper:]]\ze[[:upper:]][[:lower:]]]=], -- HTTPServer: the P
  [=[\v[^[:alnum:]_[:space:]]\ze([[:alnum:]_[:space:]]|$)]=], -- the last symbol of a group of symbols
  [=[\v^$]=], -- an empty line
}

-- True if position a comes before position b ({line, column} pairs).
local function comes_before(a, b) return a[1] < b[1] or (a[1] == b[1] and a[2] < b[2]) end

-- Nearest match of any pattern from the cursor, forward or backward; nil if there is none.
local function nearest_match(patterns, backward)
  local flags = backward and 'nbW' or 'nW'
  local nearest
  for _, pattern in ipairs(patterns) do
    local line, column = unpack(vim.fn.searchpos(pattern, flags))
    if line > 0 then
      local found = { line, column }
      if not nearest or (backward and comes_before(nearest, found)) or (not backward and comes_before(found, nearest)) then nearest = found end
    end
  end
  return nearest
end

-- Put the cursor on a {line, column} position (column counted from 1, as searchpos gives it).
local function move_cursor_to(position) vim.api.nvim_win_set_cursor(0, { position[1], position[2] - 1 }) end

-- Move `count` sub-words with the given patterns; stay put at the end / start of the file.
local function move_by_subwords(patterns, backward, count)
  for _ = 1, count do
    local target = nearest_match(patterns, backward)
    if not target then return end
    move_cursor_to(target)
  end
end

-- Last character of a line as a {line, column} position.
local function end_of_line_position(line_number) return { line_number, math.max(#vim.fn.getline(line_number), 1) } end

-- w: start of the next sub-word.
local function next_subword_start()
  local count = vim.v.count1
  local operator_pending = vim.fn.mode(true):sub(1, 2) == 'no'
  if not operator_pending then return move_by_subwords(WORD_START_PATTERNS, false, count) end
  -- Operator + w (dw, yw): like Vim, never run into the next line; cw acts like ce.
  local start_line = vim.fn.line '.'
  local current_character = vim.fn.getline('.'):sub(vim.fn.col '.', vim.fn.col '.')
  if vim.v.operator == 'c' and current_character:match '%S' then
    vim.cmd 'normal! v'
    return move_by_subwords(WORD_END_PATTERNS, false, count)
  end
  local start_position = vim.api.nvim_win_get_cursor(0)
  move_by_subwords(WORD_START_PATTERNS, false, count)
  if vim.fn.line '.' > start_line then
    -- Went past the end of the line: go back, start an inclusive selection, and end it on the last character of the line
    vim.api.nvim_win_set_cursor(0, start_position)
    vim.cmd 'normal! v'
    move_cursor_to(end_of_line_position(start_line))
  end
end

-- b: start of the current / previous sub-word.
local function previous_subword_start() move_by_subwords(WORD_START_PATTERNS, true, vim.v.count1) end

-- e: end of the current / next sub-word (the character is included for operators: de, ye).
local function next_subword_end()
  if vim.fn.mode(true):sub(1, 2) == 'no' then vim.cmd 'normal! v' end
  move_by_subwords(WORD_END_PATTERNS, false, vim.v.count1)
end

-- Map w / b / e in normal, visual and operator-pending mode.
function M.setup()
  local modes = { 'n', 'x', 'o' }
  vim.keymap.set(modes, 'w', next_subword_start, { desc = 'Next sub-word (snake_case / camelCase)' })
  vim.keymap.set(modes, 'b', previous_subword_start, { desc = 'Previous sub-word (snake_case / camelCase)' })
  vim.keymap.set(modes, 'e', next_subword_end, { desc = 'End of sub-word (snake_case / camelCase)' })
end

return M
