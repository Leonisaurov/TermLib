-- Quality corpus: utf8 library and \u escapes.
local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  if type(v) == "table" then return "<table>" end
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

C("char.roundtrip", function()
  local cps = { 0, 0x41, 0x7F, 0x80, 0x7FF, 0x800, 0xFFFF, 0x10000, 0x10FFFF }
  local out = {}
  for _, cp in ipairs(cps) do out[#out + 1] = utf8.codepoint(utf8.char(cp)) == cp end
  return table.concat(out, ",")
end)
C("char.multi", function() return #utf8.char(0x41, 0x20AC, 0x1F600) end)
C("codepoint.range", function() return utf8.codepoint("héllo", 1, -1) end)
C("codepoint.bad", function() return utf8.codepoint("\xff") end)
C("len.plain", function() return utf8.len("héllo"), #"héllo" end)
C("len.range", function() return utf8.len("héllo", 2), utf8.len("héllo", 1, 2) end)
C("len.invalid", function() return utf8.len("\xff") end)
C("len.overlong", function() return utf8.len("\xC0\x80") end)
C("len.surrogate", function() return utf8.len("\xED\xA0\x80") end)
C("len.truncated", function() return utf8.len("\xE2\x82") end)
C("len.empty", function() return utf8.len("") end)
C("offset", function()
  local s = "héllo"
  return utf8.offset(s, 1), utf8.offset(s, 2), utf8.offset(s, -1), utf8.offset(s, 4)
end)
C("offset.beyond", function() return utf8.offset("héllo", 10) end)
C("offset.zero", function() return utf8.offset("héllo", 0, 4) end)
C("offset.mid", function() return utf8.offset("héllo", 1, 3) end)
C("codes.iterate", function()
  local out = {}
  for pos, cp in utf8.codes("héllo") do out[#out + 1] = pos .. ":" .. cp end
  return table.concat(out, ",")
end)
C("codes.invalid", function()
  local ok, err
  local co = coroutine.wrap(function()
    for pos, cp in utf8.codes("a\xffb") do end
  end)
  ok, err = pcall(co)
  return ok, type(err)
end)
C("codes.empty", function()
  local n = 0
  for _ in utf8.codes("") do n = n + 1 end
  return n
end)
C("charpattern.valid", function()
  local pat = "^" .. utf8.charpattern .. "$"
  return utf8.char(0x41):match(pat) ~= nil, utf8.char(0x20AC):match(pat) ~= nil,
    utf8.char(0x10FFFF):match(pat) ~= nil, ("\xff"):match(pat) == nil
end)
C("escape.u", function() return "\u{41}", "\u{20AC}", #"\u{10FFFF}" end)
C("escape.u.long", function() return "\u{00000041}" end)
C("embedded.nul", function()
  local s = "a\0b"
  return utf8.len(s), utf8.codepoint(s, 2)
end)
