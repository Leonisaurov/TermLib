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
