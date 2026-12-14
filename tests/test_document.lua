-- Document backends and editor document features (save/search/replace).
local t = require("harness")
local tui = require("termlib")
local document = require("termlib.document")

local SAMPLE = "alpha\nbeta\ngamma\ndelta"

-- Unique per process so parallel interpreter runs never share the save file.
local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())

local BACKENDS = {
  { name = "lines", create = document.lines },
  { name = "gap", create = document.gapbuffer },
  { name = "piece", create = document.piecetable },
  { name = "indexed", create = document.indexed },
}

t.describe("document backends", function()
  for _, backend in ipairs(BACKENDS) do
    t.it(backend.name .. ": roundtrips text", function()
      local doc = backend.create(SAMPLE)
      t.eq(doc:text(), SAMPLE)
      t.eq(doc:len(), #SAMPLE)
      t.eq(doc:line_count(), 4)
      t.eq(doc:line(1), "alpha")
      t.eq(doc:line(4), "delta")
    end)

    t.it(backend.name .. ": inserts and deletes at offsets", function()
      local doc = backend.create("hello world")
      doc:insert(6, "big ")
      t.eq(doc:text(), "hello big world")
      doc:delete(6, 4)
      t.eq(doc:text(), "hello world")
    end)

    t.it(backend.name .. ": inserts newlines", function()
      local doc = backend.create("ab")
      doc:insert(1, "\n")
      t.eq(doc:text(), "a\nb")
      t.eq(doc:line_count(), 2)
      t.eq(doc:line(2), "b")
    end)

    t.it(backend.name .. ": deletes across lines", function()
      local doc = backend.create("one\ntwo\nthree")
      doc:delete(4, 4) -- removes "two\n"
      t.eq(doc:text(), "one\nthree")
    end)

    t.it(backend.name .. ": finds text", function()
      local doc = backend.create(SAMPLE)
      local pos = doc:find("gamma", 1)
      t.ok(pos ~= nil)
      t.eq(doc:text():sub(pos, pos + 4), "gamma")
      t.eq(doc:find("nope", 1), nil)
    end)

    t.it(backend.name .. ": reports memory", function()
      local doc = backend.create(SAMPLE)
      t.ok(doc:memory() >= #SAMPLE)
    end)
  end
end)

t.describe("editor document features", function()
  local function editor(text)
    local e = tui.editor{ text = text or "" }
    e:layout{ x = 1, y = 1, w = 60, h = 10 }
    return e
  end

  t.it("preserves CRLF line endings on save", function()
    local e = editor("one\r\ntwo\r\n")
    t.eq(e:raw_text(), "one\r\ntwo\r\n")
  end)

  t.it("saves atomically and detects external changes", function()
    local dir = (t.root or ".") .. "/build/tests/editor-save-" .. RUN_ID
    os.execute("mkdir -p " .. dir)
    local path = dir .. "/editor-save.txt"
    local e = editor("first version")
    local ok = e:save(path)
    t.ok(ok)
    t.not_ok(e:changed_on_disk(path))
    local f = assert(io.open(path, "w"))
    f:write("changed by another program")
    f:close()
    t.ok(e:changed_on_disk(path))
    os.remove(path)
  end)

  t.it("searches from the cursor and wraps", function()
    local e = editor("abc\ndef\nabc")
    e:goto_line(2, 1)
    local line, col = e:search("abc", true)
    t.eq(line, 3)
    t.eq(col, 1)
    local line2 = e:search("abc", true)
    t.eq(line2, 1)
  end)

  t.it("replaces all occurrences in one undo step", function()
    local e = editor("x1 x2 x3")
    local count = e:replace_all("x", "y")
    t.eq(count, 3)
    t.eq(e:text(), "y1 y2 y3")
    e:undo()
    t.eq(e:text(), "x1 x2 x3")
  end)
end)

t.describe("editor indexed storage", function()
  local function editor(text)
    local e = tui.editor{ text = text or "" }
    e:layout{ x = 1, y = 1, w = 60, h = 10 }
    return e
  end

  t.it("edits go through the indexed document", function()
    local e = editor("one\ntwo\nthree")
    t.eq(e:document():line_count(), 3)
    t.eq(e:document():text(), "one\ntwo\nthree")
    e:goto_line(2, 2)
    e:insert("X")
    t.eq(e:document():text(), "one\ntXwo\nthree")
    t.eq(e:document():line_count(), 3)
    e:backspace()
    t.eq(e:document():text(), "one\ntwo\nthree")
  end)

  t.it("undo restores the previous root instead of copying the text", function()
    local e = editor("alpha\nbeta")
    local root = e:document():checkpoint()
    e:insert("!")
    t.ok(e:document():checkpoint() ~= root)
    e:undo()
    t.ok(e:document():checkpoint() == root)
    t.eq(e:text(), "alpha\nbeta")
  end)

  t.it("handles a large document through the widget", function()
    local lines = {}
    for i = 1, 20000 do lines[i] = "line " .. i end
    local e = editor(table.concat(lines, "\n"))
    t.eq(e:document():line_count(), 20000)
    e:goto_line(20000, 1)
    e:insert("end")
    t.eq(e:document():line(20000), "endline 20000")
    e:undo()
    t.eq(e:document():line(20000), "line 20000")
  end)
end)

t.describe("indexed document", function()
  local indexed = document.indexed

  local function reference_lines(text)
    local lines = {}
    for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
    if #lines == 0 then lines = { "" } end
    return lines
  end

  t.it("matches a reference string over reproducible random operations", function()
    local seed = 12345
    local function rand(n)
      seed = (seed * 1103515245 + 12345) % 2147483648
      return seed % n
    end
    local ALPHABET = { "a", "b", "c", "\n", "é", "日", "\r\n", "x", "  " }
    local reference = "start\ntext"
    local doc = indexed(reference)
    for step = 1, 400 do
      local op = rand(3)
      if op == 1 then
        local offset = rand(#reference + 1)
        local s = ALPHABET[rand(#ALPHABET) + 1]
        doc:insert(offset, s)
        reference = reference:sub(1, offset) .. s .. reference:sub(offset + 1)
      elseif op == 2 and #reference > 0 then
        local offset = rand(#reference)
        local n = rand(math.min(8, #reference - offset)) + 1
        doc:delete(offset, n)
        reference = reference:sub(1, offset) .. reference:sub(offset + n + 1)
      end
      t.eq(doc:text(), reference, "step " .. step .. " text")
      t.eq(doc:len(), #reference, "step " .. step .. " length")
      local lines = reference_lines(reference)
      t.eq(doc:line_count(), #lines, "step " .. step .. " line count")
      local probe_line = rand(#lines) + 1
      t.eq(doc:line(probe_line), lines[probe_line], "step " .. step .. " line " .. probe_line)
      local probe_offset = rand(#reference + 1)
      local expected_line = 1
      for position = 1, probe_offset do
        if reference:sub(position, position) == "\n" then expected_line = expected_line + 1 end
      end
      t.eq(doc:line_of_offset(probe_offset), expected_line, "step " .. step .. " line of offset")
    end
  end)

  t.it("groups undo and redo without copying the document", function()
    local doc = indexed("hello")
    doc:begin_group()
    doc:insert(5, " world")
    doc:insert(11, "!")
    doc:end_group()
    t.eq(doc:text(), "hello world!")
    t.ok(doc:can_undo())
    t.ok(doc:undo())
    t.eq(doc:text(), "hello")
    t.ok(doc:redo())
    t.eq(doc:text(), "hello world!")
    t.not_ok(doc:can_redo())
  end)

  t.it("keeps offsets coherent on a single very long line", function()
    local long = string.rep("0123456789", 100000) -- 1 MB, one line
    local doc = indexed(long)
    t.eq(doc:line_count(), 1)
    doc:insert(500000, "XYZ")
    t.eq(doc:len(), #long + 3)
    t.eq(doc:line(1):sub(500001, 500003), "XYZ")
    doc:delete(500000, 3)
    t.eq(doc:text(), long)
  end)

  t.it("maps line and column to byte offsets", function()
    local doc = indexed("one\ntwo\nthree")
    t.eq(doc:line_offset(1), 0)
    t.eq(doc:line_offset(2), 4)
    t.eq(doc:line_offset(3), 8)
    t.eq(doc:offset(2, 2), 5)
    local line, col = doc:line_col(9)
    t.eq(line, 3)
    t.eq(col, 2)
  end)

  t.it("preserves CRLF content byte for byte", function()
    local doc = indexed("one\r\ntwo\r\n")
    t.eq(doc:line(1), "one\r")
    t.eq(doc:line(2), "two\r")
    doc:insert(0, "zero\r\n")
    t.eq(doc:text(), "zero\r\none\r\ntwo\r\n")
    t.eq(doc:line_count(), 4)
  end)

  t.it("finds plain text across piece boundaries like the full text", function()
    local corpus = {
      "hello world",
      "a\nb\nc",
      string.rep("x", 4094) .. "needle" .. string.rep("y", 4094) .. "needle",
      string.rep("lorem ipsum ", 900),
    }
    for _, text in ipairs(corpus) do
      local doc = indexed(text)
      for _, query in ipairs({ "needle", "a", "\n", "lorem", "missing", "xy" }) do
        for _, init in ipairs({ 0, 1, 4093, 4095, 4096, #text - 1, #text }) do
          local expected = text:find(query, init + 1, true)
          t.eq(doc:find_plain(query, init), expected and expected - 1 or nil,
            string.format("%q at %d in text of %d bytes", query, init, #text))
        end
      end
    end
    t.eq(indexed("abc"):find_plain(""), nil)
    t.eq(indexed("abc"):find_plain("abc", 99), nil)
  end)
end)

t.describe("indexed document transactions", function()
  local indexed = document.indexed

  t.it("groups multiple edits into one undo step", function()
    local doc = indexed("hello")
    local result = doc:transaction(function(d)
      d:insert(0, "A")
      d:insert(6, "B")
      return "done"
    end)
    t.eq(result, "done")
    t.eq(doc:text(), "AhelloB")
    t.ok(doc:undo())
    t.eq(doc:text(), "hello")
    t.not_ok(doc:can_undo())
  end)

  t.it("rolls back on error and leaves no history entry", function()
    local doc = indexed("hello")
    doc:insert(0, "x") -- one real undo step
    local before = doc:text()
    t.error_matches(function()
      doc:transaction(function(d)
        d:insert(0, "bad")
        d:delete(0, 2)
        error("boom")
      end)
    end, "boom")
    t.eq(doc:text(), before)
    t.ok(doc:undo())
    t.eq(doc:text(), "hello")
  end)

  t.it("nested transactions are savepoints", function()
    local doc = indexed("abc")
    doc:transaction(function(d)
      d:insert(0, "1")
      local ok = pcall(function()
        d:transaction(function(inner)
          inner:insert(0, "2")
          error("inner")
        end)
      end)
      t.not_ok(ok)
      t.eq(d:text(), "1abc")
      d:insert(0, "3")
    end)
    t.eq(doc:text(), "31abc")
    doc:undo()
    t.eq(doc:text(), "abc")
  end)
end)
