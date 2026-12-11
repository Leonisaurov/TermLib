local t = require("harness")
local utf8 = require("termlib.utf8")

t.describe("utf8.decode", function()
  t.it("decodes ASCII", function()
    local cp, i = utf8.decode("abc", 1)
    t.eq(cp, 97)
    t.eq(i, 2)
  end)

  t.it("decodes 2-byte sequences", function()
    local cp, i = utf8.decode("é", 1)
    t.eq(cp, 0xE9)
    t.eq(i, 3)
  end)

  t.it("decodes 3-byte sequences", function()
    local cp, i = utf8.decode("日", 1)
    t.eq(cp, 0x65E5)
    t.eq(i, 4)
  end)

  t.it("decodes 4-byte sequences", function()
    local cp, i = utf8.decode("🎮", 1)
    t.eq(cp, 0x1F3AE)
    t.eq(i, 5)
  end)

  t.it("rejects invalid lead bytes", function()
    local cp, i = utf8.decode("\255", 1)
    t.eq(cp, nil)
    t.eq(i, 2)
  end)

  t.it("rejects truncated sequences", function()
    local cp = utf8.decode("\226\130", 1)
    t.eq(cp, nil)
  end)

  t.it("rejects overlong encodings", function()
    t.eq(utf8.decode("\192\175", 1), nil)
  end)

  t.it("rejects surrogates", function()
    t.eq(utf8.decode("\237\160\128", 1), nil)
  end)
end)

t.describe("utf8.encode", function()
  t.it("roundtrips ASCII, 2, 3 and 4 byte codepoints", function()
    for _, cp in ipairs({ 65, 0xE9, 0x65E5, 0x1F3AE, 0x10FFFF }) do
      local s = utf8.encode(cp)
      t.eq((utf8.decode(s, 1)), cp, "codepoint " .. cp)
    end
  end)
end)

t.describe("utf8 helpers", function()
  t.it("counts codepoints", function()
    t.eq(utf8.len("héllo"), 5)
    t.eq(utf8.len("日本語"), 3)
  end)

  t.it("iterates characters", function()
    local out = {}
    for ch, cp in utf8.chars("aé日") do out[#out + 1] = ch .. ":" .. cp end
    t.eq(table.concat(out, ","), "a:97,é:233,日:26085")
  end)

  t.it("slices by codepoint", function()
    t.eq(utf8.sub("añb日", 2, 3), "ñb")
  end)

  t.it("truncates by codepoint", function()
    t.eq(utf8.truncate("añb日", 3), "añb")
    t.eq(utf8.truncate("abc", 0), "")
  end)
end)
