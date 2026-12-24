local t = require("harness")
local u = require("termlib.unicode")

t.describe("unicode segmentation", function()
  t.it("keeps plain text as single-codepoint clusters", function()
    t.eq(u.len("hello"), 5)
    local list = u.split("abc")
    t.eq(#list, 3)
    t.eq(list[1], "a")
  end)

  t.it("joins combining marks", function()
    local s = "a\204\129" -- a + U+0301
    t.eq(u.len(s), 1)
    t.eq(u.split(s)[1], s)
  end)

  t.it("joins CRLF", function()
    t.eq(u.len("\r\n"), 1)
    t.eq(u.len("a\r\nb"), 3)
  end)

  t.it("joins Hangul jamo sequences", function()
    -- L V T (U+1100 U+1161 U+11A8)
    local s = "\225\132\128\225\133\161\225\134\168"
    t.eq(u.len(s), 1)
  end)

  t.it("joins emoji modifiers", function()
    local thumbs = "👍🏽" -- U+1F44D U+1F3FD
    t.eq(u.len(thumbs), 1)
  end)

  t.it("joins ZWJ emoji sequences", function()
    local family = "👨‍👩‍👧" -- man ZWJ woman ZWJ girl
    t.eq(u.len(family), 1)
  end)

  t.it("pairs regional indicators", function()
    t.eq(u.len("🇪🇸"), 1)
    t.eq(u.len("🇪🇸🇪🇸"), 2)
    -- an odd indicator is its own cluster
    t.eq(u.len("🇪🇸🇪"), 2)
  end)

  t.it("breaks around control characters", function()
    t.eq(u.len("a\27b"), 3)
  end)

  t.it("iterates clusters with byte positions", function()
    local starts = {}
    for _, start in u.clusters("é日") do starts[#starts + 1] = start end
    t.eq(#starts, 2)
    t.eq(starts[1], 1)
    t.eq(starts[2], 3)
  end)
end)

t.describe("unicode width", function()
  t.it("measures ASCII and combining marks", function()
    t.eq(u.strwidth("abc"), 3)
    t.eq(u.strwidth("a\204\129"), 1)
  end)

  t.it("measures CJK as wide", function()
    t.eq(u.strwidth("日本"), 4)
  end)

  t.it("measures emoji clusters as wide (not per codepoint)", function()
    t.eq(u.strwidth("👍🏽"), 2)
    t.eq(u.strwidth("👨‍👩‍👧"), 2)
    t.eq(u.strwidth("🇪🇸"), 2)
  end)

  t.it("honors the ambiguous width policy", function()
    local narrow = { ambiguous = "narrow", emoji = "wide" }
    local wide = { ambiguous = "wide", emoji = "wide" }
    t.eq(u.strwidth("α", narrow), 1)
    t.eq(u.strwidth("α", wide), 2)
    t.eq(u.strwidth("─", narrow), 1)
    t.eq(u.strwidth("─", wide), 2)
  end)

  t.it("honors the emoji width policy", function()
    local narrow = { ambiguous = "narrow", emoji = "narrow" }
    t.eq(u.strwidth("🎮", narrow), 1)
    t.eq(u.strwidth("🎮", { ambiguous = "narrow", emoji = "wide" }), 2)
  end)

  t.it("never splits clusters when truncating", function()
    local family = "👨‍👩‍👧"
    t.eq(u.truncate(family .. "x", 2), family)
    t.eq(u.truncate(family .. "x", 1), "")
    t.eq(u.truncate("日本", 3), "日")
  end)

  t.it("fits and slices by columns", function()
    t.eq(u.fit("日本", 4), "日本")
    t.eq(u.fit("ab", 4, "right"), "  ab")
    t.eq(u.slice("日本abc", 2, 3), "本a")
  end)
end)

t.describe("unicode ASCII fast paths", function()
  local u = require("termlib.unicode")

  t.it("matches the general path for ASCII clusters and widths", function()
    local s = "plain ASCII 123"
    local clusters = {}
    for c in u.clusters(s) do clusters[#clusters + 1] = c end
    t.eq(#clusters, #s)
    t.eq(table.concat(clusters), s)
    t.eq(u.width("a"), 1)
    t.eq(u.width(" "), 1)
    t.eq(u.width("\n"), 0)
    t.eq(u.width("\27"), 0)
    t.eq(u.strwidth("abc\ndef\t"), 6)
    t.eq(u.strwidth(""), 0)
  end)

  t.it("uses ASCII fast paths for len, truncate, slice, fit and sanitize", function()
    t.eq(u.len("hello"), 5)
    t.eq(u.truncate("hello", 3), "hel")
    local s, w = u.truncate("hello", 9)
    t.eq(s, "hello")
    t.eq(w, 5)
    t.eq(u.truncate("hello", 0), "")
    t.eq(u.slice("abcdef", 2, 3), "cde")
    t.eq(u.fit("abc", 5, "right"), "  abc")
    local clean = "plain path/file.lua:12"
    t.eq(u.sanitize(clean), clean)
    t.eq(u.sanitize("a\tb\nc\r\27d"), "a→b␤c␤·d")
    -- Cached cluster splits agree with a fresh mixed sample and repeated calls.
    local mixed = "a\204\129 日本 👨‍👩‍👧"
    local first = table.concat(u.split(mixed), "|")
    local second = table.concat(u.split(mixed), "|")
    t.eq(first, "a\204\129| |日|本| |👨‍👩‍👧")
    t.eq(second, first)
  end)
end)
