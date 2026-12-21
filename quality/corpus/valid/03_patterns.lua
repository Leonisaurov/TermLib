-- Quality corpus: pattern matching edge cases (full pattern library).
local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  return tostring(v)
end
local function C(tag, f)
  io.write("CASE ", tag, "\n")
  local r = table.pack(pcall(f))
  if not r[1] then
    if type(r[2]) == "string" then print("  ERROR <string>") else print("  ERROR " .. fmt(r[2])) end
    return
  end
  local parts = {}
  for i = 2, r.n do parts[#parts + 1] = fmt(r[i]) end
  print("  " .. table.concat(parts, "\t"))
end

C("classes", function()
  local s = "aA1 _\t\n.%;"
  local out = {}
  for _, cls in ipairs({ "%a", "%A", "%d", "%D", "%l", "%u", "%s", "%S", "%w", "%W", "%p", "%x", "%c" }) do
    local n = 0
    for _ in s:gmatch(cls) do n = n + 1 end
    out[#out + 1] = cls .. "=" .. n
  end
  return table.concat(out, ",")
end)
C("set.ranges", function() return ("a1_z"):gsub("[%a%d]", "X"), ("abc"):gsub("[^b]", "Y") end)
C("magic.escape", function() return ("a.b*c"):gsub("%.", "!"), ("[x]"):match("%[(.*)%]") end)
C("anchors", function() return ("abc"):match("^a"), ("abc"):match("c$"), ("abc"):match("^b"), ("abc"):find("^b") end)
C("balanced", function() return ("a(b(c)d)e"):match("%b()"), ("a(b"):match("%b()"), ("[]x]"):match("%b[]") end)
C("frontier", function()
  local words = {}
  for w in ("THE (quick) fox"):gmatch("%f[%a]%a+") do words[#words + 1] = w end
  return table.concat(words, ",")
end)
C("captures.nested", function() return ("abc=123"):match("(%a+)=(%d+)") end)
C("captures.position", function() return ("hello"):find("()ll()") end)
C("captures.backref", function() return ("abcabc"):match("(abc)%1"), ("abca"):match("(abc)%1") end)
C("captures.greedy", function() return ("<a><b>"):match("<(.*)>"), ("<a><b>"):match("<(.-)>") end)
C("quantifiers", function() return ("aaa"):match("a*"), ("aaa"):match("a+"), ("aaa"):match("a-"), ("aaa"):match("a?"), ("aaa"):match("a*$") end)
C("max.expand", function() return ("aaaaaaaaaaaaaaaaaaaa"):match("a*b") end)
C("gsub.captures", function() return ("hello world"):gsub("(%w+) (%w+)", "%2 %1") end)
C("gsub.percent0", function() return ("abc"):gsub("b", "[%0]") end)
C("gsub.bad.capture", function() return ("abc"):gsub("(a)", "%2") end)
C("gsub.table.missing", function() return ("$x $y"):gsub("%$(%w+)", { x = "X" }) end)
C("gsub.n", function() return ("aaaa"):gsub("a", "b", 2) end)
C("gsub.func.nil", function() return ("abc"):gsub("%a", function() return nil end) end)
C("gsub.func.false", function() return ("abc"):gsub("%a", function() return false end) end)
C("gmatch.captures", function()
  local out = {}
  for k, v in ("a=1,b=2"):gmatch("(%w+)=(%w+)") do out[#out + 1] = k .. v end
  return table.concat(out, ",")
end)
C("find.special.init", function() return ("abc"):find("b", -1), ("abc"):find("b", 0), ("abc"):find("b", 10) end)
C("match.init", function() return ("abcabc"):match("b", 3) end)
C("malformed.eof.percent", function() return ("x"):match("%") end)
C("malformed.set", function() return ("x"):match("[") end)
C("malformed.capture", function() return ("x"):match("(x") end)
C("malformed.balance", function() return ("x"):match("%bx") end)
C("malformed.invalid.capture", function() return ("x"):match("%2") end)
C("malformed.missing.arg", function() return ("x"):match("%b(") end)
C("pattern.with.nul", function() return ("a\0b"):find("\0", 1, true), ("a\0b"):gsub("\0", "-") end)
C("class.locale.c", function() return ("é"):match("%a"), ("é"):match(".") end)
C("gmatch.anchor", function()
  local out = {}
  for m in ("abcabc"):gmatch("^a") do out[#out + 1] = m end
  return #out
end)
