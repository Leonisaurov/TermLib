local t = require("harness")
local w = require("termlib.wcwidth")

t.describe("wcwidth", function()
  t.it("ASCII is width 1", function()
    t.eq(w.charwidth(65), 1)
    t.eq(w.strwidth("hello"), 5)
  end)

  t.it("combining marks are width 0", function()
    t.eq(w.charwidth(0x0301), 0) -- combining acute
    t.eq(w.strwidth("a\204\129"), 1)
  end)

  t.it("CJK and emoji are width 2", function()
    t.eq(w.charwidth(0x65E5), 2) -- 日
    t.eq(w.charwidth(0x1F3AE), 2) -- 🎮
    t.eq(w.strwidth("日本"), 4)
  end)

  t.it("control characters are width -1", function()
    t.eq(w.charwidth(9), -1)
    t.eq(w.charwidth(0), -1)
  end)

  t.it("truncates by display width", function()
    local s, width = w.truncate("ab日本", 4)
    t.eq(s, "ab日")
    t.eq(width, 4)
  end)

  t.it("never splits a wide character", function()
    local s = w.truncate("日本", 3)
    t.eq(s, "日")
  end)

  t.it("fits with alignment", function()
    t.eq(w.fit("ab", 5), "ab   ")
    t.eq(w.fit("ab", 5, "right"), "   ab")
    t.eq(w.fit("ab", 5, "center"), " ab  ")
  end)

  t.it("slices by display columns", function()
    t.eq(w.slice("abcdef", 2, 3), "cde")
    t.eq(w.slice("日本abc", 2, 3), "本a")
  end)
end)
