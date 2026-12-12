-- The five distinct text concepts: bytes, codepoints, grapheme clusters,
-- logical edit positions and physical terminal columns.
local t = require("harness")
local unicode = require("termlib.unicode")
local utf8 = require("termlib.utf8")
local Screen = require("termlib.screen")

local function codepoint_count(s)
  local n = 0
  for _ in utf8.chars(s) do n = n + 1 end
  return n
end

t.describe("text concepts", function()
  t.it("ZWJ family: 18 bytes, 5 codepoints, 1 grapheme, 2 columns", function()
    local family = "👨‍👩‍👧"
    t.eq(#family, 18)
    t.eq(codepoint_count(family), 5)
    t.eq(unicode.len(family), 1)
    t.eq(unicode.strwidth(family), 2)
  end)

  t.it("CJK: 3 bytes, 1 codepoint, 1 grapheme, 2 columns", function()
    t.eq(#"日", 3)
    t.eq(codepoint_count("日"), 1)
    t.eq(unicode.len("日"), 1)
    t.eq(unicode.strwidth("日"), 2)
  end)

  t.it("combining accent: 1 grapheme, 1 column", function()
    local s = "a\204\129"
    t.eq(#s, 3)
    t.eq(codepoint_count(s), 2)
    t.eq(unicode.len(s), 1)
    t.eq(unicode.strwidth(s), 1)
  end)

  t.it("variation selectors change presentation width", function()
    t.eq(unicode.strwidth("❤"), 1)          -- text presentation
    t.eq(unicode.strwidth("❤️"), 2)         -- heart + VS16
    t.eq(unicode.strwidth("🎮︎"), 1)         -- emoji + VS15 (text)
    t.eq(unicode.strwidth("🎮"), 2)
  end)

  t.it("regional indicators", function()
    t.eq(unicode.len("🇪🇸"), 1)
    t.eq(unicode.strwidth("🇪🇸"), 2)
    t.eq(unicode.len("🇪🇸🇪🇸"), 2)
  end)

  t.it("Indic conjuncts (GB9c)", function()
    local conjunct = "क्ष" -- ka + virama + ssa
    t.eq(unicode.len(conjunct), 1)
    t.eq(unicode.len("कष"), 2) -- without the virama linker
  end)

  t.it("Hangul decomposed vs composed", function()
    local decomposed = "\225\132\128\225\133\161\225\134\168" -- L V T
    t.eq(unicode.len(decomposed), 1)
    t.eq(unicode.len("각"), 1)
    t.eq(unicode.strwidth(decomposed), 2)
    t.eq(unicode.strwidth("각"), 2)
  end)

  t.it("invalid UTF-8 bytes are kept as one cluster each", function()
    local invalid = "\255\254"
    t.eq(unicode.len(invalid), 2)
  end)

  t.it("logical edit positions count clusters, not bytes", function()
    local chars = unicode.split("a👨‍👩‍👧日")
    t.eq(#chars, 3)
    t.eq(chars[2], "👨‍👩‍👧")
  end)
end)

t.describe("wide graphemes on screen", function()
  t.it("a ZWJ family occupies one lead cell and one continuation", function()
    local s = Screen.new(8, 1)
    s:print(1, 1, "👨‍👩‍👧x")
    t.eq(s.cells[1][1].ch, "👨‍👩‍👧")
    t.eq(s.cells[1][1].w, 2)
    t.ok(s.cells[1][2].cont)
    t.eq(s.cells[1][3].ch, "x")
  end)

  t.it("overwriting a family clears both halves", function()
    local s = Screen.new(8, 1)
    s:print(1, 1, "👨‍👩‍👧")
    s:print(2, 1, "b")
    t.eq(s.cells[1][1].ch, " ")
    t.eq(s.cells[1][2].ch, "b")
  end)

  t.it("clipping refuses the half outside the region", function()
    local s = Screen.new(8, 1)
    s:push_clip(3, 1, 1, 1)
    s:print(2, 1, "日") -- wide char starts outside the clip
    s:pop_clip()
    t.eq(s:to_string(), "")
  end)
end)
