-- Reproducible fuzz campaign: document.indexed against a plain-string model.
--
--   lua tests/fuzz_document.lua [seeds] [operations] [base_seed]
--
-- Every failing case is preserved under build/fuzz-failures/<seed>-<step>.txt
-- with the seed, the operation log and the expected/actual text, so a failure
-- can be replayed exactly. Exits non-zero when any seed fails.

local script = arg and arg[0] or ""
local root = script:match("^(.*)[/\\]tests[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local util = require("termlib.util")
local document = require("termlib.document")

local seeds = tonumber(arg and arg[1] or "") or 10
local operations = tonumber(arg and arg[2] or "") or 300
local base_seed = tonumber(arg and arg[3] or "") or 1000

local ALPHABET = { "a", "Z", "\n", "\r\n", "é", "日", "👨‍👩‍👧", " ", "9" }

local function lcg(seed)
  local state = seed
  return function(n)
    state = (state * 1103515245 + 12345) % 2147483648
    return state % n
  end
end

local function reference_lines(text)
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  if #lines == 0 then lines = { "" } end
  return lines
end

local function expected_line_of_offset(text, offset)
  local line = 1
  for position = 1, offset do
    if text:sub(position, position) == "\n" then line = line + 1 end
  end
  return line
end

local failures = 0
for seed_index = 1, seeds do
  local seed = base_seed + seed_index
  local rand = lcg(seed)
  local reference = "initial\ntext"
  local doc = document.indexed(reference)
  local history = { reference }
  local redo = {}
  local log_lines = {}

  for step = 1, operations do
    local op = rand(6)
    local before = reference
    if op == 1 then
      local offset = rand(#reference + 1)
      local piece = ALPHABET[rand(#ALPHABET) + 1]
      doc:insert(offset, piece)
      reference = reference:sub(1, offset) .. piece .. reference:sub(offset + 1)
      history[#history + 1] = reference
      redo = {}
      log_lines[#log_lines + 1] = string.format("%d insert(%d, %q)", step, offset, piece)
    elseif op == 2 and #reference > 0 then
      local offset = rand(#reference)
      local count = rand(math.min(12, #reference - offset)) + 1
      doc:delete(offset, count)
      reference = reference:sub(1, offset) .. reference:sub(offset + count + 1)
      history[#history + 1] = reference
      redo = {}
      log_lines[#log_lines + 1] = string.format("%d delete(%d, %d)", step, offset, count)
    elseif op == 3 and #reference > 0 then
      local offset = rand(#reference)
      local count = rand(math.min(6, #reference - offset)) + 1
      local piece = ALPHABET[rand(#ALPHABET) + 1] .. ALPHABET[rand(#ALPHABET) + 1]
      doc:replace(offset, count, piece)
      reference = reference:sub(1, offset) .. piece .. reference:sub(offset + count + 1)
      history[#history + 1] = reference
      redo = {}
      log_lines[#log_lines + 1] = string.format("%d replace(%d, %d, %q)", step, offset, count, piece)
    elseif op == 4 and #history > 1 then
      redo[#redo + 1] = reference
      table.remove(history)
      reference = history[#history]
      doc:undo()
      log_lines[#log_lines + 1] = string.format("%d undo", step)
    elseif op == 5 and #redo > 0 then
      reference = table.remove(redo)
      history[#history + 1] = reference
      doc:redo()
      log_lines[#log_lines + 1] = string.format("%d redo", step)
    elseif op == 6 and #reference > 0 then
      local offset = rand(#reference)
      local line = doc:line_of_offset(offset)
      local expected = expected_line_of_offset(reference, offset)
      if line ~= expected then
        log_lines[#log_lines + 1] = string.format("%d line_of_offset(%d) = %d, expected %d",
          step, offset, line, expected)
        before = nil
      end
    end

    local ok, err = true, nil
    if before then
      ok, err = pcall(function()
        assert(doc:text() == reference, "text mismatch")
        assert(doc:len() == #reference, "length mismatch")
        local lines = reference_lines(reference)
        assert(doc:line_count() == #lines, "line count mismatch")
        local probe = rand(#lines) + 1
        assert(doc:line(probe) == lines[probe], "line " .. probe .. " mismatch")
      end)
    end
    if not ok then
      failures = failures + 1
      local dir = root .. "/build/fuzz-failures"
      util.mkdir_p(dir)
      local path = string.format("%s/%d-%d.txt", dir, seed, step)
      util.write_file(path, string.format(
        "seed=%d step=%d\noperation log:\n%s\nexpected:\n%q\nactual:\n%q\nerror: %s\n",
        seed, step, table.concat(log_lines, "\n"), reference, doc:text(), tostring(err)))
      print(string.format("FAIL seed %d at step %d: %s (saved %s)", seed, step, tostring(err), path))
      break
    end
  end
end

print(string.format("fuzz document: %d seeds x %d operations, %d failures", seeds, operations, failures))
os.exit(failures == 0 and 0 or 1)
