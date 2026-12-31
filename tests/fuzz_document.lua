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
local offset_fixtures = {
  { "newline", "a\nb" },
  { "crlf", "a\r\nb" },
  { "utf8-bytes", "éx\nz" },
}
for _, fixture in ipairs(offset_fixtures) do
  local doc = document.indexed(fixture[2])
  for offset = 0, #fixture[2] do
    local expected = expected_line_of_offset(fixture[2], offset)
    local actual = doc:line_of_offset(offset)
    if actual ~= expected then
      failures = failures + 1
      print(string.format("FAIL %s byte offset %d: got line %d, expected %d",
        fixture[1], offset, actual, expected))
    end
  end
end
for seed_index = 1, seeds do
  local seed = base_seed + seed_index
  local rand = lcg(seed)
  local reference = "initial\ntext"
  local doc = document.indexed(reference)
  local history = { reference }
  local redo = {}
  local snapshots = {}
  local log_lines = {}

  for step = 1, operations do
    local op = rand(6) + 1
    local before = reference
    local immediate_failure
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
        immediate_failure = string.format("line_of_offset(%d) = %d, expected %d",
          step, offset, line, expected)
        log_lines[#log_lines + 1] = string.format("%d %s", step, immediate_failure)
        before = nil
      end
    end

    -- Interleave bounded compaction with the edits and keep checkpoints
    -- alive: every snapshot must still restore exactly at the end.
    if step % 7 == 0 then
      doc:compact{ window_bytes = 4096, max_segment_bytes = 16384 }
      log_lines[#log_lines + 1] = string.format("%d compact", step)
    end
    if step % 25 == 0 then
      snapshots[#snapshots + 1] = { root = doc:checkpoint(), text = reference }
    end

    local ok, err = immediate_failure == nil, immediate_failure
    if before and ok then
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
      os.execute("mkdir -p \"" .. dir .. "\"")
      local path = string.format("%s/%d-%d.txt", dir, seed, step)
      local out = assert(io.open(path, "w"))
      out:write(string.format(
        "seed=%d step=%d\noperation log:\n%s\nexpected:\n%q\nactual:\n%q\nerror: %s\n",
        seed, step, table.concat(log_lines, "\n"), reference, doc:text(), tostring(err)))
      out:close()
      print(string.format("FAIL seed %d at step %d: %s (saved %s)", seed, step, tostring(err), path))
      break
    end
  end

  -- Every checkpoint taken during the campaign must still restore exactly,
  -- after all the compactions that happened since.
  local current = doc:checkpoint()
  for index, snapshot in ipairs(snapshots) do
    doc:restore(snapshot.root)
    local ok, err = pcall(function()
      assert(doc:text() == snapshot.text, "snapshot text mismatch")
      local lines = reference_lines(snapshot.text)
      assert(doc:line_count() == #lines, "snapshot line count mismatch")
      for line = 1, #lines do
        assert(doc:line(line) == lines[line], "snapshot line " .. line .. " mismatch")
      end
    end)
    if not ok then
      failures = failures + 1
      print(string.format("FAIL seed %d snapshot %d: %s", seed, index, tostring(err)))
      break
    end
  end
  doc:restore(current)
end

print(string.format("fuzz document: %d seeds x %d operations, %d failures", seeds, operations, failures))
os.exit(failures == 0 and 0 or 1)
