-- TermLib: ANSI/VT escape sequence helpers.
-- Every function returns a string; nothing is written to any stream here.

local M = {}

local ESC = "\27"
M.ESC = ESC

--- Build a CSI sequence from raw parts: ansi.csi("1;31", "m").
function M.csi(...)
  return ESC .. "[" .. table.concat({...})
end

--- Move the cursor to 1-based column x, row y.
function M.move(x, y)
  return ESC .. "[" .. y .. ";" .. x .. "H"
end
M.goto_xy = M.move

function M.up(n) return ESC .. "[" .. (n or 1) .. "A" end
function M.down(n) return ESC .. "[" .. (n or 1) .. "B" end
function M.right(n) return ESC .. "[" .. (n or 1) .. "C" end
function M.left(n) return ESC .. "[" .. (n or 1) .. "D" end
function M.next_line(n) return ESC .. "[" .. (n or 1) .. "E" end
function M.prev_line(n) return ESC .. "[" .. (n or 1) .. "F" end
function M.column(n) return ESC .. "[" .. (n or 1) .. "G" end
function M.save() return ESC .. "7" end
function M.restore() return ESC .. "8" end
function M.home() return ESC .. "[H" end

function M.hide_cursor() return ESC .. "[?25l" end
function M.show_cursor() return ESC .. "[?25h" end
function M.clear() return ESC .. "[2J" end
function M.clear_line() return ESC .. "[2K" end
function M.clear_to_end() return ESC .. "[0J" end

function M.reset() return ESC .. "[0m" end

--- SGR from a parameter string such as "1;31" ("" means reset).
function M.sgr(params)
  if not params or params == "" then return ESC .. "[0m" end
  return ESC .. "[" .. params .. "m"
end

--- Enter or leave the alternate screen buffer.
function M.alt_screen(on)
  return ESC .. (on and "[?1049h" or "[?1049l")
end

function M.bracketed_paste(on)
  return ESC .. (on and "[?2004h" or "[?2004l")
end

function M.mouse(on)
  return ESC .. (on and "[?1000h" or "[?1000l")
end

function M.mouse_sgr(on)
  return ESC .. (on and "[?1006h" or "[?1006l")
end

function M.autowrap(on)
  return ESC .. (on and "[?7h" or "[?7l")
end

function M.cursor_shape(shape)
  -- shape: "block" | "underline" | "bar" | "blink_block" | ...
  local map = {
    block = 2, blink_block = 1, underline = 4, blink_underline = 3,
    bar = 6, blink_bar = 5,
  }
  local n = map[shape]
  if not n then return "" end
  return ESC .. "[" .. n .. " q"
end

return M
