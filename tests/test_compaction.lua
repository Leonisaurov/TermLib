-- Segment reclamation, incremental defragmentation and history budgets.
--
-- Invariants: the text is byte-identical before and after every compaction,
-- every live snapshot still restores exactly, undo/redo keeps working, and
-- the retained memory of a bounded workload stops growing.
local t = require("harness")
local tui = require("termlib")
local document = require("termlib.document")
local indexed = document.indexed

local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())

local function reference_lines(text)
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  if #lines == 0 then lines = { "" } end
  return lines
end

local function heap_kb()
  collectgarbage("collect")
  collectgarbage("collect")
  return collectgarbage("count")
end

t.describe("indexed document compaction", function()
  t.it("reclaims dead bytes of partially referenced segments", function()
    local doc = indexed("")
    doc:set_undo_limit(0)
    local block = string.rep("0123456789", 500) -- 5000 bytes, two segments
    doc:insert(0, block)
    doc:delete(1000, 3000)
    local expected = block:sub(1, 1000) .. block:sub(4001)
    t.eq(doc:text(), expected)
    local before = doc:stats()
    local report = doc:compact_segments{ max_segment_bytes = 1048576 }
    t.eq(doc:text(), expected)
    t.ok(report.reclaimed > 0, "expected reclaimed bytes")
    t.ok(doc:stats().segment_bytes < before.segment_bytes,
      "expected fewer stored segment bytes")
  end)

  t.it("external snapshots survive repeated compaction and restore exactly", function()
    local doc = indexed("alpha\nbeta\ngamma")
    doc:set_undo_limit(0)
    local reference = "alpha\nbeta\ngamma"
    local snap1 = doc:checkpoint()
    doc:insert(0, "start ")
    reference = "start " .. reference
    local snap2 = doc:checkpoint()
    doc:delete(3, 5)
    reference = reference:sub(1, 3) .. reference:sub(9)
    doc:insert(0, string.rep("z", 6000))
    reference = string.rep("z", 6000) .. reference
    for _ = 1, 3 do
      doc:compact{ window_bytes = 512, max_segment_bytes = 1048576 }
    end
    t.eq(doc:text(), reference)

    doc:restore(snap1)
    t.eq(doc:text(), "alpha\nbeta\ngamma")
    t.eq(doc:line_count(), 3)
    t.eq(doc:line(2), "beta")

    doc:restore(snap2)
    t.eq(doc:text(), "start alpha\nbeta\ngamma")

    -- The snapshots are still valid after another compaction round.
    doc:compact{ window_bytes = 512, max_segment_bytes = 1048576 }
    doc:restore(snap1)
    t.eq(doc:text(), "alpha\nbeta\ngamma")
  end)

  t.it("undo and redo keep working across compaction", function()
    local doc = indexed("one two")
    doc:insert(3, " inserted")
    doc:compact{ window_bytes = 512, max_segment_bytes = 1048576 }
    t.ok(doc:undo())
    t.eq(doc:text(), "one two")
    t.ok(doc:redo())
    t.eq(doc:text(), "one inserted two")
  end)

  t.it("can redo an undo that reached an empty document", function()
    local doc = indexed("x")
    doc:delete(0, 1)
    t.eq(doc:text(), "")
    t.ok(doc:undo())
    t.eq(doc:text(), "x")
    t.ok(doc:redo())
    t.eq(doc:text(), "")
  end)

  t.it("disabling the history drops stale redo state", function()
    local doc = indexed("a")
    doc:insert(1, "b")
    t.ok(doc:undo())
    t.eq(doc:text(), "a")
    doc:set_undo_limit(0)
    doc:insert(1, "c")
    t.not_ok(doc:redo())
    t.eq(doc:text(), "ac")
  end)

  t.it("bounded work per compaction call", function()
    local doc = indexed("")
    doc:set_undo_limit(0)
    local reference = ""
    for i = 1, 40 do
      local block = string.rep(string.char(97 + i % 26), 2000)
      doc:insert(0, block)
      reference = block .. reference
      doc:delete(500, 1000)
      reference = reference:sub(1, 500) .. reference:sub(1501)
    end
    local report = doc:compact_segments{ max_segment_bytes = 1048576, max_bytes = 8192 }
    t.ok(report.deferred > 0, "expected segments deferred to the next call")
    t.ok(report.segments <= 6, "a call did more segments than its byte budget: " .. report.segments)
    local guard = 0
    repeat
      report = doc:compact_segments{ max_segment_bytes = 1048576, max_bytes = 8192 }
      guard = guard + 1
    until report.deferred == 0 or guard > 100
    t.eq(report.deferred, 0, "the bounded pass must converge in a few calls")
    t.eq(doc:text(), reference)
    -- Everything left is fully live: one more pass rebuilds nothing.
    report = doc:compact_segments{ max_segment_bytes = 1048576, max_bytes = 8192 }
    t.eq(report.compacted, 0)
  end)

  t.it("a group root is preserved across compaction", function()
    local doc = indexed("hello")
    doc:begin_group()
    doc:insert(5, " world")
    doc:compact{ window_bytes = 512, max_segment_bytes = 1048576 }
    doc:end_group()
    t.eq(doc:text(), "hello world")
    t.ok(doc:undo())
    t.eq(doc:text(), "hello")
  end)

  t.it("dropped checkpoints stop pinning segments", function()
    local doc = indexed("abc")
    doc:set_undo_limit(0)
    doc:insert(0, string.rep("q", 20000))
    local snap = doc:checkpoint()
    doc:delete(0, 20000)
    local held = doc:measure().total.segment_bytes
    t.ok(held >= 20000, "the live snapshot should retain the block, got " .. held)
    snap = nil
    collectgarbage("collect")
    collectgarbage("collect")
    local released = doc:measure().total.segment_bytes
    t.ok(released < held - 15000,
      string.format("expected the block to be released (%d -> %d)", held, released))
  end)

  t.it("defrag coalesces the current tree without changing content", function()
    local text = string.rep("abcdefghij", 4000) -- 40 KB, one line
    local doc = indexed(text)
    doc:set_undo_limit(0)
    for i = 1, 400 do
      local at = (i * 977) % (doc:len() + 1)
      doc:insert(at, "x")
      doc:delete(at, 1)
    end
    local before = doc:stats()
    t.ok(before.fragmentation > 3,
      "expected a fragmented tree, got " .. before.fragmentation)
    local guard = 0
    repeat
      local step = doc:defrag{ window_bytes = 8192 }
      guard = guard + 1
    until step.wrapped or guard > 100
    t.eq(doc:text(), text)
    t.eq(doc:line_count(), 1)
    local after = doc:stats()
    t.ok(after.fragmentation < 1.5,
      "expected a coalesced tree, got " .. after.fragmentation)
  end)

  t.it("defrag keeps checkpoints valid", function()
    local doc = indexed("hello world\nsecond line")
    doc:set_undo_limit(0)
    local snap = doc:checkpoint()
    for _ = 1, 50 do
      doc:insert(5, "abc")
      doc:delete(5, 3)
    end
    repeat
      local step = doc:defrag{ window_bytes = 64 }
    until step.wrapped
    doc:restore(snap)
    t.eq(doc:text(), "hello world\nsecond line")
  end)

  t.it("unicode and mixed line endings survive compaction byte for byte", function()
    local reference = "one\r\n二👨‍👩‍👧\ntres é\n"
    local doc = indexed(reference)
    doc:set_undo_limit(0)
    doc:insert(5, "x\ny")
    reference = reference:sub(1, 5) .. "x\ny" .. reference:sub(6)
    doc:delete(2, 3)
    reference = reference:sub(1, 2) .. reference:sub(6)
    doc:compact{ window_bytes = 512, max_segment_bytes = 1048576 }
    doc:compact{ window_bytes = 512, max_segment_bytes = 1048576 }
    t.eq(doc:text(), reference)
    local lines = reference_lines(reference)
    t.eq(doc:line_count(), #lines)
    for i, line in ipairs(lines) do t.eq(doc:line(i), line, "line " .. i) end
    local offset = math.floor(#reference / 2)
    t.eq(doc:line_of_offset(offset) , (function()
      local count = 1
      for position = 1, offset do
        if reference:sub(position, position) == "\n" then count = count + 1 end
      end
      return count
    end)())
  end)

  t.it("search across piece boundaries after compaction", function()
    local corpus = {
      string.rep("x", 4094) .. "needle" .. string.rep("y", 4094) .. "needle",
      string.rep("lorem ipsum ", 900) .. "needle",
      "a\nb\nneedle\nc",
    }
    for _, text in ipairs(corpus) do
      local doc = indexed(text)
      doc:set_undo_limit(0)
      local middle = math.floor(#text / 2)
      doc:insert(middle, "Z")
      text = text:sub(1, middle) .. "Z" .. text:sub(middle + 1)
      doc:delete(middle, 1)
      text = text:sub(1, middle) .. text:sub(middle + 2)
      doc:compact{ window_bytes = 4096, max_segment_bytes = 1048576 }
      for _, query in ipairs({ "needle", "a", "\n", "lorem", "missing", "xy" }) do
        for _, init in ipairs({ 0, 1, 4093, 4095, 4096, #text - 1, #text }) do
          local expected = text:find(query, init + 1, true)
          t.eq(doc:find_plain(query, init), expected and expected - 1 or nil,
            string.format("%q at %d in text of %d bytes", query, init, #text))
        end
      end
    end
  end)

  t.it("handles large block insertions and deletions", function()
    local doc = indexed("head")
    doc:set_undo_limit(0)
    local block = string.rep("line of a big block\n", 50000) -- ~950 KB
    doc:insert(4, block)
    local reference = "head" .. block
    t.eq(doc:len(), #reference)
    doc:delete(100, 500000)
    reference = reference:sub(1, 100) .. reference:sub(100 + 500000 + 1)
    doc:compact{ max_segment_bytes = 1048576, window_bytes = 65536 }
    local guard = 0
    repeat
      local step = doc:defrag{ window_bytes = 65536 }
      guard = guard + 1
    until step.wrapped or guard > 1000
    t.eq(doc:text(), reference)
    t.eq(doc:line_count(), (function()
      local _, count = reference:gsub("\n", "\n")
      return count + 1
    end)())
  end)

  t.it("released documents do not accumulate memory", function()
    local before = heap_kb()
    for _ = 1, 20 do
      local doc = indexed(string.rep("payload ", 6000))
      doc:insert(10, string.rep("x", 2000))
      doc:delete(10, 2000)
    end
    local after = heap_kb()
    local growth = after - before
    t.ok(growth < 512, string.format("heap grew %.1f KB across 20 dropped documents", growth))
  end)
end)

t.describe("editor compaction", function()
  local function editor(opts)
    opts = opts or {}
    opts.text = opts.text or ""
    local e = tui.editor(opts)
    e:layout{ x = 1, y = 1, w = 80, h = 20 }
    return e
  end

  t.it("multi-cursor edit stays correct across compaction and undo", function()
    local e = editor{ text = "abc\ndef\nghi" }
    e.secondary = { { line = 2, col = 1 } }
    e:goto_line(1, 1)
    e:insert("X")
    t.eq(e:text(), "Xabc\nXdef\nghi")
    e:compact{ force_defrag = true }
    t.eq(e:text(), "Xabc\nXdef\nghi")
    e:undo()
    t.eq(e:text(), "abc\ndef\nghi")
  end)

  t.it("word-wrap drawing is unaffected", function()
    local e = editor{ text = string.rep("wrapped line with words ", 200), wrap = true }
    local screen = tui.screen.new(80, 20)
    e:draw(screen)
    local before = {}
    for i, row in ipairs(e._visible_rows) do
      before[i] = row.line .. ":" .. row.from .. ":" .. row.to
    end
    e:compact{ force_defrag = true }
    e:draw(screen)
    for i, row in ipairs(e._visible_rows) do
      t.eq(row.line .. ":" .. row.from .. ":" .. row.to, before[i], "row " .. i)
    end
  end)

  t.it("saves mixed line endings after compaction", function()
    local dir = (t.root or ".") .. "/build/tests/compaction-save-" .. RUN_ID
    os.execute("mkdir -p " .. dir)
    local path = dir .. "/mixed.txt"
    local e = editor{ text = "one\r\ntwo\r\nthree" }
    e:goto_line(2, 1)
    e:insert("X")
    e:compact{ force_defrag = true }
    t.ok(e:save(path))
    local f = assert(io.open(path, "rb"))
    local data = f:read("*a")
    f:close()
    t.eq(data, "one\r\nXtwo\r\nthree")
    os.remove(path)
  end)

  t.it("history byte budget trims the oldest entries", function()
    local e = editor{ text = "start", max_undo_bytes = 60000, max_undo = 500, auto_compact = false }
    for _ = 1, 120 do
      e:goto_line(1, 1)
      e:insert(string.rep("a", 200))
    end
    t.eq(#e.undo_stack, 120)
    e:compact()
    t.ok(#e.undo_stack < 120,
      "expected the budget to trim history, kept " .. #e.undo_stack)
    t.ok(#e.undo_stack > 0, "expected some undo steps to survive")
    local text = e:text()
    e:undo()
    t.ok(e:text() ~= text, "undo must still restore a previous state")
  end)

  t.it("auto compaction bounds fragmentation under sustained editing", function()
    local e = editor{ text = string.rep("line\n", 500), compact_every = 64 }
    for i = 1, 2000 do
      local doc = e:document()
      local at = (i * 131) % (doc:len() + 1)
      e:goto_line(doc:line_of_offset(at), 1)
      e:insert("x")
      e:backspace()
    end
    local stats = e:document():stats()
    t.ok(stats.fragmentation < 50,
      "expected bounded fragmentation, got " .. stats.fragmentation)
  end)

  t.it("history budget also trims redo-only state", function()
    local e = editor{ text = "start", max_undo_bytes = 0, auto_compact = false }
    for _ = 1, 5 do
      e:goto_line(1, 1)
      e:insert("x")
    end
    for _ = 1, 5 do e:undo() end
    t.eq(#e.undo_stack, 0)
    t.ok(#e.redo_stack > 0, "expected redo entries")
    e:compact()
    t.eq(#e.redo_stack, 0, "one compaction must reach the budget")
  end)

  t.it("one compaction reaches a zero budget", function()
    local e = editor{ text = "start", max_undo_bytes = 0, auto_compact = false }
    for _ = 1, 5 do
      e:goto_line(1, 1)
      e:insert("x")
    end
    e:compact()
    t.eq(#e.undo_stack, 0)
  end)
end)
