-- string.pack/unpack/packsize: integers of every size, endianness,
-- alignment, floats, strings, round-trips and the argument checks.
local function hex(s)
  local out = {}
  for i = 1, #s do out[i] = ("%02x"):format(s:byte(i)) end
  return table.concat(out, " ")
end

local function show(tag, ...)
  local parts = {}
  for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
  print(tag, table.concat(parts, " | "))
end

show("b", hex(string.pack("b", -2)), hex(string.pack("B", 255)))
show("h", hex(string.pack("h", -2)), hex(string.pack("H", 65535)))
show("j", hex(string.pack("j", -2)), hex(string.pack("J", -1)))
show("i1", hex(string.pack("i1", -2)), hex(string.pack("I1", 255)))
show("i3", hex(string.pack("i3", -2)), hex(string.pack("I3", 0x123456)))
show("i8", hex(string.pack("i8", -2)))
show("i16", hex(string.pack("i16", -2)))
show("i16 pos", hex(string.pack("i16", 2)))
show(">i4", hex(string.pack(">i4", 0x01020304)))
show("<i4", hex(string.pack("<i4", 0x01020304)))
show("=i4", hex(string.pack("=i4", 0x01020304)))
show("x", hex(string.pack("i4x i4", 1, 2)))
show("X", hex(string.pack("!4i1Xi4i1", 1, 2, 3)))
show("!4", hex(string.pack("!4i4i8", 1, 2)), string.packsize("!4i4i8"))
show("!16", hex(string.pack("!16i1i8", 1, 2)), string.packsize("!16i1i8"))
show("f", hex(string.pack("f", 1.5)), string.unpack("f", string.pack("f", 1.5)))
show("d", hex(string.pack("d", -0.25)), string.unpack("d", string.pack("d", -0.25)))
show("n", hex(string.pack("n", 3.5)), string.unpack("n", string.pack("n", 3.5)))
show("c", hex(string.pack("c3", "ab")), #string.pack("c0", ""))
show("z", hex(string.pack("z", "ab")))

local packed = string.pack("s1i4", "hi", -7)
show("s1i4", hex(packed), string.unpack("s1i4", packed))
show("s2", hex(string.pack("s2", "hi")))
show("pos", string.unpack("i4", string.pack("i4i4", 1, 2), 5))

show("packsize", string.packsize("i4i8"), string.packsize("b"), string.packsize("!8i1i8"))

-- argument checks: the reference and LuaNC must both reject
-- The exact error text is not contracted: only that the call is rejected.
local function rejects(tag, f, ...)
  print("reject " .. tag, (pcall(f, ...)))
end
rejects("c2 too long", string.pack, "c2", "abc")
rejects("i1 overflow", string.pack, "i1", 128)
rejects("I1 overflow", string.pack, "I1", 256)
rejects("s1 too long", string.pack, "s1", string.rep("a", 300))
rejects("z with zero", string.pack, "z", "a\0b")
rejects("packsize s", string.packsize, "s")
rejects("packsize z", string.packsize, "z")
rejects("packsize X", string.packsize, "X")
rejects("invalid option", string.packsize, "q")
rejects("bad size", string.packsize, "i17")
rejects("bad alignment", string.packsize, "!3i4")
rejects("short data", string.unpack, "i4", "ab")
rejects("unfinished z", string.unpack, "z", "abc")
show("I16 roundtrip", string.unpack("I16", string.pack("I16", -1)))

-- Every integer size round-trips, including the sign extension beyond 8.
for size = 1, 16 do
  local s = string.pack("i" .. size, -3)
  print("int", size, #s, string.unpack("i" .. size, s))
end
for size = 1, 16 do
  local s = string.pack("I" .. size, 7)
  print("uint", size, #s, string.unpack("I" .. size, s))
end
