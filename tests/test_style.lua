local t = require("harness")
local style = require("termlib.style")

t.describe("style", function()
  t.it("parses attributes and named colors", function()
    local st = style.parse("bold red")
    t.eq(st:sgr(), "1;31")
  end)

  t.it("parses background after 'on'", function()
    t.eq(style.parse("bold white on blue"):sgr(), "1;37;44")
  end)

  t.it("parses fg:/bg: prefixes", function()
    t.eq(style.parse("fg:green bg:#000000"):sgr(), "32;48;2;0;0;0")
  end)

  t.it("parses 256 colors", function()
    t.eq(style.parse("196"):sgr(), "38;5;196")
    t.eq(style.parse("bg:21"):sgr(), "48;5;21")
  end)

  t.it("parses bright colors", function()
    t.eq(style.parse("bright_red"):sgr(), "91")
    t.eq(style.parse("on bright_blue"):sgr(), "104")
  end)

  t.it("keeps a canonical attribute order", function()
    t.eq(style.parse("underline bold"):sgr(), style.parse("bold underline"):sgr())
  end)

  t.it("rejects unknown tokens", function()
    t.error_matches(function() style.parse("sparkly") end, "unknown style token")
  end)

  t.it("merges styles", function()
    local merged = style.parse("bold red"):merge(style.parse("underline blue"))
    t.eq(merged:sgr(), "1;4;34")
  end)

  t.it("accepts raw SGR strings", function()
    t.eq(style.sgr("1;31"), "1;31")
    t.eq(style.sgr("bold red"), "1;31")
    t.eq(style.sgr(nil), "")
  end)
end)
