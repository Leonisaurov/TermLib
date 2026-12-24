local H = require("harness")
local lexer = require("luanc.frontend.lexer")

local function tags(src)
  local out = {}
  for _, t in ipairs(lexer.tokenize(src)) do
    if t.tag == "name" or t.tag == "number" then
      out[#out + 1] = t.tag .. ":" .. (t.tag == "name" and t.value or t.value.text)
    elseif t.tag == "string" then
      out[#out + 1] = "string:" .. t.value
    else
      out[#out + 1] = t.tag
    end
  end
  return table.concat(out, " ")
end

H.test("lexer: keywords, names and symbols", function()
  H.eq(tags("local x = 1 + y"), "local name:x = number:1 + name:y eof")
  H.eq(tags("if a then b() end"), "if name:a then name:b ( ) end eof")
  H.eq(tags("a.b:c(...)"), "name:a . name:b : name:c ( ... ) eof")
  H.eq(tags("x = a // b << 2 >> 1 & ~3 | 4 ~ 5"), "name:x = name:a // name:b << number:2 >> number:1 & ~ number:3 | number:4 ~ number:5 eof")
end)

H.test("lexer: short strings and escapes", function()
  H.eq(tags('"hello"'), "string:hello eof")
  H.eq(tags("'it\\'s'"), "string:it's eof")
  H.eq(tags('"a\\nb"'), "string:a\nb eof")
  H.eq(tags('"\\65\\66\\67"'), "string:ABC eof")
  H.eq(tags('"\\x41\\x42"'), "string:AB eof")
  H.eq(tags('"\\u{20AC}"'), "string:\226\130\172 eof")
  H.eq(tags('"a\\z   ' .. "\n" .. '  b"'), "string:ab eof")
  H.eq(tags('"line\\\ncont"'), "string:line\ncont eof")
  H.eq(tags('"\\0"'), "string:\0 eof")
end)

H.test("lexer: long strings and comments", function()
  H.eq(tags("[[abc]]"), "string:abc eof")
  H.eq(tags("[==[a ]=] b]==]"), "string:a ]=] b eof")
  H.eq(tags("[[\nfirst]]"), "string:first eof")
  H.eq(tags("[[a\r\nb]]"), "string:a\nb eof")
  H.eq(tags("-- comment\nx"), "name:x eof")
  H.eq(tags("--[[ long\ncomment ]] x"), "name:x eof")
  H.eq(tags("--[==[ still ]] open ]==] y"), "name:y eof")
  H.eq(tags("a --[[c]] b"), "name:a name:b eof")
end)

H.test("lexer: numbers", function()
  local function num(src)
    local t = lexer.tokenize(src)[1]
    return t.value.kind, t.value.text
  end
  H.eq(select(1, num("42")), "int")
  H.eq(select(1, num("1.5")), "float")
  H.eq(select(1, num("1e3")), "float")
  H.eq(select(1, num(".5")), "float")
  H.eq(select(1, num("5.")), "float")
  H.eq(select(1, num("0x10")), "int")
  H.eq(select(1, num("0x1p4")), "float")
  H.eq(select(1, num("0x1.8")), "float")
  H.eq(select(1, num("9223372036854775807")), "int")
  H.eq(select(1, num("9223372036854775808")), "float")
  H.eq(lexer.tokenize("0x10")[1].value.value, 16)
  H.eq(lexer.tokenize("0x1p4")[1].value.value, 16)
  H.eq(lexer.tokenize("0x1.8")[1].value.value, 1.5)
  -- host independent: no 64-bit wrap on 5.3+ hosts
  H.ok(lexer.tokenize("0xFFFFFFFFFFFFFFFF")[1].value.value > 1e18)
end)

H.test("lexer: malformed numbers", function()
  H.fails(function() lexer.tokenize("1..2") end, "malformed number")
  H.fails(function() lexer.tokenize("0x") end, "malformed number")
  H.fails(function() lexer.tokenize("1e") end, "malformed number")
  H.fails(function() lexer.tokenize("1e+") end, "malformed number")
  H.fails(function() lexer.tokenize("0x.p1") end, "malformed number")
  H.fails(function() lexer.tokenize("1a") end, "malformed number")
end)

H.test("lexer: errors", function()
  H.fails(function() lexer.tokenize('"abc') end, "unfinished string")
  H.fails(function() lexer.tokenize("[[abc") end, "unfinished long string")
  H.fails(function() lexer.tokenize("--[[abc") end, "unfinished long comment")
  H.fails(function() lexer.tokenize('"\\q"') end, "invalid escape sequence")
  H.fails(function() lexer.tokenize('"\\300"') end, "decimal escape too large")
  H.fails(function() lexer.tokenize('"\\xZZ"') end, "hexadecimal digit expected")
  H.fails(function() lexer.tokenize('"\\u{110000000}"') end, "UTF%-8 value too large")
  H.eq(lexer.tokenize("$")[1].tag, "$")  -- any byte is a token; the parser reports it
end)

H.test("lexer: positions", function()
  local toks = lexer.tokenize("local x\n  = 5")
  H.eq(toks[1].line, 1); H.eq(toks[1].col, 1)
  H.eq(toks[3].line, 2); H.eq(toks[3].col, 3)
  H.eq(toks[4].line, 2); H.eq(toks[4].col, 5)
end)

H.test("lexer: shebang and empty input", function()
  H.eq(tags("#!/usr/bin/env lua\nprint(1)"), "name:print ( number:1 ) eof")
  H.eq(tags(""), "eof")
  H.eq(tags("   \n\t "), "eof")
end)

H.test("lexer: CRLF lines", function()
  local toks = lexer.tokenize("a\r\nb")
  H.eq(toks[2].line, 2)
  local toks2 = lexer.tokenize("a\n\rb")
  H.eq(toks2[2].line, 2)
end)
