-- The platform shape of string.pack and its first documented round-trips
-- (the opening checks of the official tpack.lua), printed rather than
-- asserted so a mismatch shows the exact values.
local pack, packsize, unpack = string.pack, string.packsize, string.unpack
print(packsize("h"), packsize("i"), packsize("l"), packsize("T"),
  packsize("j"), packsize("f"), packsize("d"), packsize("n"))
print(pack("i2", 1) == "\1\0", packsize("!xXi16"))
print(unpack("B", pack("B", 0xff)))
print(unpack("b", pack("b", 0x7f)))
print(unpack("b", pack("b", -0x80)))
print(unpack("H", pack("H", 0xffff)))
print(unpack("h", pack("h", 0x7fff)))
print(unpack("h", pack("h", -0x8000)))
print(unpack("L", pack("L", 0xffffffff)))
print(unpack("l", pack("l", 0x7fffffff)))
print(unpack("l", pack("l", -0x80000000)))
