-- Reproducible fuzz campaign: the Editor widget against a plain-string model.
--
--   lua tests/fuzz_editor.lua [seeds] [operations] [base_seed]
--
-- Each seed drives a random sequence of edits, cursor moves, multi-cursor
-- inserts, selections and undo/redo. After every step the editor text (and
-- the indexed document behind it) must equal the reference model, and an
-- undo must restore the pre-step text exactly. Every failing case is
-- preserved under build/fuzz-editor-failures/<seed>-<step>.txt with the seed,
-- the operation log and the expected/actual text, so it can be replayed.
-- Exits non-zero when any seed fails.

local script = arg and arg[0] or ""
local root = script:match("^(.*)[/\\]tests[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local util = require("termlib.util")
local unicode = require("termlib.unicode")
local tui = require("termlib")

local seeds = tonumber(arg and arg[1] or "") or 10
local operations = tonumber(arg and arg[2] or "") or 200
local base_seed = tonumber(arg and arg[3] or "") or 7000

local ALPHABET = { "a", "Z", " ", "9", "é", "日", "👨‍👩‍👧", "\n", "x", "--" }

local function lcg(seed)
  local state = seed
  return function(n)
    state = (state * 1103515245 + 12345) % 2147483648
    return state % n
  end
end

local function lines_of(text)
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  if #lines == 0 then lines = { "" } end
  return lines
end

-- Independent position mapping: 1-based byte position of (line, grapheme col).
local function byte_position(text, line_no, col)
  local lines = lines_of(text)
  local start = 1
  for i = 1, line_no - 1 do start = start + #lines[i] + 1 end
  local clusters = unicode.split(lines[line_no] or "")
  local bytes = 0
  for i = 1, math.min(col - 1, #clusters) do bytes = bytes + #clusters[i] end
  return start + bytes
end

local function clamp(text, line_no, col)
  local lines = lines_of(text)
  line_no = math.max(1, math.min(#lines, line_no))
  local count = unicode.len(lines[line_no])
  return line_no, math.max(1, math.min(count + 1, col))
end

local function insert_ref(text, line_no, col, s)
  local position = byte_position(text, line_no, col)
  local out = text:sub(1, position - 1) .. s .. text:sub(position)
  local newlines, last = 0, 1
  for p in s:gmatch("()\n") do newlines = newlines + 1; last = p + 1 end
  if newlines == 0 then
    return out, line_no, col + unicode.len(s)
  end
  return out, line_no + newlines, unicode.len(s:sub(last)) + 1
end

local function backspace_ref(text, line_no, col)
  if col > 1 then
    local lines = lines_of(text)
    local clusters = unicode.split(lines[line_no])
    local size = #clusters[col - 1]
    local position = byte_position(text, line_no, col)
    return text:sub(1, position - 1 - size) .. text:sub(position), line_no, col - 1
  elseif line_no > 1 then
    local lines = lines_of(text)
    local previous = unicode.len(lines[line_no - 1])
    local position = byte_position(text, line_no, 1)
    return text:sub(1, position - 2) .. text:sub(position), line_no - 1, previous + 1
  end
  return text, line_no, col
end

local function delete_ref(text, line_no, col)
  local lines = lines_of(text)
  local clusters = unicode.split(lines[line_no])
  if col <= #clusters then
    local position = byte_position(text, line_no, col)
    return text:sub(1, position - 1) .. text:sub(position + #clusters[col])
  elseif line_no < #lines then
    local position = byte_position(text, line_no, col)
    return text:sub(1, position - 1) .. text:sub(position + 1)
  end
  return text
end

local function move_ref(text, line_no, col, key)
  local lines = lines_of(text)
  local count = unicode.len(lines[line_no])
  if key == "left" then
    if col > 1 then return line_no, col - 1 end
    if line_no > 1 then return line_no - 1, unicode.len(lines[line_no - 1]) + 1 end
  elseif key == "right" then
    if col <= count then return line_no, col + 1 end
    if line_no < #lines then return line_no + 1, 1 end
  elseif key == "up" then
    return math.max(1, line_no - 1), col
  elseif key == "down" then
    return math.min(#lines, line_no + 1), col
  elseif key == "home" then
    return line_no, 1
  elseif key == "end" then
    return line_no, count + 1
  end
  return line_no, col
end

local failures = 0

local function save_failure(seed, step, log_lines, expected, actual)
  local dir = root .. "/build/fuzz-editor-failures"
  os.execute("mkdir -p " .. util.shell_quote(dir))
  local path = dir .. "/" .. seed .. "-" .. step .. ".txt"
  local out = {
    "seed: " .. seed,
    "step: " .. step,
    "operations:",
  }
  for _, entry in ipairs(log_lines) do out[#out + 1] = "  " .. entry end
  out[#out + 1] = "expected: " .. string.format("%q", expected)
  out[#out + 1] = "actual:   " .. string.format("%q", actual)
  local file = assert(io.open(path, "w"))
  file:write(table.concat(out, "\n") .. "\n")
  file:close()
  return path
end

for seed_index = 1, seeds do
  local seed = base_seed + seed_index
  local rand = lcg(seed)
  local editor = tui.editor{ text = "initial\ntext" }
  editor:layout{ x = 1, y = 1, w = 60, h = 10 }
  local reference = "initial\ntext"
  local line_no, col = 1, 1
  editor:goto_line(line_no, col)
  local log_lines = {}

  for step = 1, operations do
    local op = rand(12)
    local before = reference
    local entry
    -- The model tracks one cursor; drop any extra cursors before the
    -- single-cursor operations so both sides see the same state.
    if op ~= 11 then editor.secondary = {} end

    if op <= 3 then -- insert
      local s = ""
      for _ = 1, rand(3) + 1 do s = s .. ALPHABET[rand(#ALPHABET) + 1] end
      editor:insert(s)
      reference, line_no, col = insert_ref(reference, line_no, col, s)
      entry = string.format("insert(%q) at %d:%d", s, line_no, col)
    elseif op == 4 then -- backspace
      editor:backspace()
      reference, line_no, col = backspace_ref(reference, line_no, col)
      entry = string.format("backspace -> %d:%d", line_no, col)
    elseif op == 5 then -- delete forward
      editor:delete_forward()
      reference = delete_ref(reference, line_no, col)
      entry = string.format("delete_forward at %d:%d", line_no, col)
    elseif op <= 9 then -- move
      local keys = { "left", "right", "up", "down", "home", "end" }
      local key = keys[rand(#keys) + 1]
      editor["move_" .. key](editor)
      line_no, col = move_ref(reference, line_no, col, key)
      entry = string.format("move_%s -> %d:%d", key, line_no, col)
    elseif op == 10 then -- select all and replace
      local s = ALPHABET[rand(#ALPHABET) + 1]
      editor:select_all()
      editor:insert(s)
      editor:goto_line(1, 1)
      reference = s
      line_no, col = 1, 1
      entry = string.format("select_all + insert(%q)", s)
    elseif op == 11 then -- multi-cursor insert
      local text = reference
      local cursors = {}
      for _ = 1, rand(3) + 1 do
        local l, c = clamp(text, rand(#lines_of(text)) + 1, rand(6) + 1)
        cursors[#cursors + 1] = { line = l, col = c }
      end
      table.sort(cursors, function(a, b)
        if a.line ~= b.line then return a.line > b.line end
        return a.col > b.col
      end)
      local s = ALPHABET[rand(4) + 1] -- ASCII, no newline for the model
      local expected = text
      local positions = {}
      for _, cursor in ipairs(cursors) do
        positions[#positions + 1] = byte_position(text, cursor.line, cursor.col)
      end
      table.sort(positions, function(a, b) return a > b end)
      for _, position in ipairs(positions) do
        expected = expected:sub(1, position - 1) .. s .. expected:sub(position)
      end
      editor.cursor = { line = cursors[1].line, col = cursors[1].col }
      editor.secondary = {}
      for i = 2, #cursors do editor.secondary[#editor.secondary + 1] = cursors[i] end
      editor:insert(s)
      reference = expected
      line_no, col = clamp(reference, 1, 1)
      editor:goto_line(1, 1)
      entry = string.format("multi insert(%q) at %d cursors", s, #cursors)
    else -- undo/redo round trip
      local s = ALPHABET[rand(#ALPHABET) + 1]
      editor:insert(s)
      local after = editor:text()
      editor:undo()
      local undone = editor:text()
      editor:redo()
      local redone = editor:text()
      local ok = undone == before and redone == after
      log_lines[#log_lines + 1] = string.format("%d undo/redo roundtrip", step)
      if not ok then
        failures = failures + 1
        local path = save_failure(seed, step, log_lines, before .. " | " .. after,
          undone .. " | " .. redone)
        print("FAIL seed " .. seed .. " step " .. step .. " (undo/redo) -> " .. path)
        break
      end
      reference = after
      line_no, col = clamp(reference, line_no, col)
      entry = "undo/redo roundtrip"
    end

    log_lines[#log_lines + 1] = string.format("%d %s", step, entry or "?")
    local actual = editor:text()
    local doc_text = editor:document():text()
    local expected_lines = lines_of(reference)
    local ok = actual == reference
      and doc_text == reference
      and editor:document():line_count() == #expected_lines
    if ok then
      local probe = rand(#expected_lines) + 1
      ok = editor:document():line(probe) == expected_lines[probe]
    end
    if not ok then
      failures = failures + 1
      local path = save_failure(seed, step, log_lines, reference, actual)
      print("FAIL seed " .. seed .. " step " .. step .. " -> " .. path)
      break
    end
    line_no, col = clamp(reference, line_no, col)
  end
  if failures == 0 then
    io.write("seed " .. seed .. " ok (" .. operations .. " ops)\n")
  end
end

print(string.format("fuzz editor: %d seeds x %d operations, %d failures",
  seeds, operations, failures))
os.exit(failures == 0 and 0 or 1)
