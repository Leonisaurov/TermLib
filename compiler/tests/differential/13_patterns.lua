local s = "hello world from lua"
print(s:find("world"))
print(s:find("o", 6))
print(s:find("o", -3))
print(s:find("xyz"))
print(s:find(".", 1, true))
print(s:match("(%a+) (%a+)"))
print(s:match("%w+$"))
print(("abc123"):match("%d+"))
print(("abc123"):match("(%a+)(%d+)"))
print(("key=value"):match("(%w+)=(%w+)"))
for w in s:gmatch("%a+") do io.write(w, "|") end print()
for k, v in ("a=1,b=2"):gmatch("(%w+)=(%w+)") do io.write(k, ":", v, ";") end print()
print(("hello"):gsub("l", "L"))
print(("hello"):gsub("l", "L", 1))
print(("hello world"):gsub("(%w+)", "<%1>"))
print(("hello"):gsub("", "-"))
print(("abc"):gsub("%a", { a = 1, b = false }))
print(("abc"):gsub("%a", function(c) return c:upper() end))
print(("a1b2"):gsub("%d", function(d) return tonumber(d) * 2 end))
print((" x "):match("^%s*(.-)%s*$"))
print(("[[nested]]"):match("%[%[(.-)%]%]"))
print(("f(a(b)c)"):match("%b()"))
print(("THE (quick) fox"):match("%((%a+)%)"))
print(("hello"):find("()ll()"))
print(("abc"):gsub(".", "%0%0"))
print(("abc"):gsub("(a)", "%1%1"))
print(("a-b-c"):gsub("-", "%%"))
print(("abc"):match(".-$"))
print(("abc"):find("^b"), ("abc"):find("^a"))
print(("a.b.c"):gsub("%.", "/"))
print(("hello world"):gsub("o", "0", 1))
print(("one two three"):gsub("%s+", "_"))
print(("abc"):gsub("b", function() return nil end))
print(("abc"):gsub("b", function() return false end))
print(("abc"):gsub("b", function() return 42 end))
print(("abc"):gsub("b", "%%"))
print(pcall(function() return ("x"):match("[") end) and "pattern error handled")
print(("x"):match("[") ~= nil)
-- Differentially exercise every byte against the Lua 5.4 pattern-class
-- matrix, including the uppercase complement forms and embedded NUL.
local class_codes = { "a", "c", "d", "g", "l", "p", "s", "u", "w", "x", "z",
  "A", "C", "D", "G", "L", "P", "S", "U", "W", "X", "Z" }
local class_digest = 0
for byte = 0, 255 do
  local subject = string.char(byte)
  for _, class_code in ipairs(class_codes) do
    class_digest = (class_digest * 131 + (subject:match("%" .. class_code) and 1 or 0)) % 2147483647
  end
end
print("all-byte pattern-class digest", class_digest)
-- complement classes (%S %A %D %W ...) are the negation of the lowercase ones
for _, s in ipairs({ "a b\tc", "  x  ", "12ab34", "!?" }) do
  print(("[" .. s .. "]"), (s:gsub("%S+", "<%0>")))
  print(s:gsub("%A+", "."))
  print(s:gsub("%D+", "#"))
  print(s:gsub("%W+", "_"))
end
print(("abc"):match("%S+"), (" abc"):match("^%S+"), ("abc"):find("%S+"))
