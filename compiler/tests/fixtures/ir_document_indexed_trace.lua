return function(iterations, seed)
seed = seed or 0
local function one_trace(trace_seed)
  local suffix = string.rep(string.char(97 + (trace_seed % 26)), trace_seed % 4)
  local initial = "alpha\r\nbeta\nγamma" .. suffix
  local d = DOC_DOCUMENT.new(initial)
  local expected = initial
  local root0 = d:checkpoint()

  d:insert(5, "!\n")
  expected = expected:sub(1, 5) .. "!\n" .. expected:sub(6)
  local root1 = d:checkpoint()
  d:replace(8, 4, "BETA\r\n")
  expected = expected:sub(1, 8) .. "BETA\r\n" .. expected:sub(13)
  local expected_after_replace = expected
  d:delete(1, 2)
  expected = expected:sub(1, 1) .. expected:sub(4)
  assert(d:text() == expected, "edit text mismatch")
  assert(d:line_count() == 4, "line count mismatch")
  assert(d:line_of_offset(10) == 2, "line offset mismatch")
  local found = assert(d:find_plain("BETA", 0), "probe not found")
  assert(d:text():sub(found + 1, found + 4) == "BETA", "probe text mismatch")
  assert(d:line_col(10) == 2, "edited offset line/column mismatch")

  local compacted_before = d:text()
  d:compact{ window_bytes = 4096, max_segment_bytes = 16384 }
  assert(d:text() == compacted_before, "compact changed visible text")
  d:defrag{ window_bytes = 4096 }
  assert(d:text() == compacted_before, "defrag changed visible text")
  assert(d:undo() and d:text() == expected_after_replace, "undo restore mismatch")
  assert(d:undo(), "second undo missing")
  assert(d:redo() and d:text() == expected_after_replace, "redo mismatch")
  assert(d:text() ~= initial, "redo failed to reapply edit")
  -- Keep both historical roots live across a full collection. They must still
  -- restore exact byte strings and offsets after later edits/compaction.
  collectgarbage("collect")
  d:restore(root1)
  local expected1 = "alpha!\n\r\nbeta\nγamma" .. suffix
  assert(d:text() == expected1, "checkpoint restore mismatch")
  assert(d:line_of_offset(10) == 3 and d:line_col(10) == 3,
    "checkpoint restored offset mismatch")
  collectgarbage("collect")
  d:restore(root0)
  assert(d:text() == initial, "original checkpoint restore mismatch")
  assert(d:line_of_offset(8) == 2 and d:line_col(8) == 2,
    "original checkpoint restored offset mismatch")
  d:insert(#initial, "\n終")
  expected = initial .. "\n終"
  assert(d:text() == expected and d:line_count() == 4, "unicode/CRLF final mismatch")
  local line, col = d:line_col(#initial + 1)
  assert(line == 4 and col == 1, "final line/column mismatch")
  local stats = d:stats()
  local measure = d:measure()
  return #expected, d:line_count(), stats.nodes, measure.total.bytes, expected
end

local checksum, final_bytes, nodes, heap_estimate = 0, 0, 0, 0
for i = 1, iterations do
  local trace_seed = seed + i - 1
  local bytes, lines, node_count, measured = one_trace(trace_seed)
  checksum = checksum + bytes + lines * 17 + trace_seed % 97
  final_bytes, nodes, heap_estimate = bytes, node_count, measured
end
return string.format("iterations=%d;seed=%d;checksum=%d;final_bytes=%d;lines=%d;nodes=%d;lua_heap_estimate=%d", iterations, seed, checksum, final_bytes, 4, nodes, heap_estimate)
end
