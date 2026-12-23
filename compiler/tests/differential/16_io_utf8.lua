-- File handles, utf8 and the extended os functions.
local path = os.tmpname()

local f = assert(io.open(path, "wb"))
assert(f:write("line one\n", "line ", 2, "\n", "bin\0data\n"))
assert(f:close())
print(io.type(f))
print(io.type(42))

local r = assert(io.open(path, "rb"))
print(r:read("l"))
print(r:read("L"))
print(r:read(2))
print((r:read("a")):byte(4)) -- embedded zero preserved
print(r:read("a"))          -- nil at EOF
r:seek("set", 0)
print(r:read("n"))
r:close()

local n = 0
for line in io.lines(path) do n = n + 1 end
print("lines", n)

local out = assert(io.open(path, "w"))
io.output(out)
io.write("via output\n")
io.close()
print(io.type(out))

print(os.remove(path))
print((io.open(path)))
print(io.open("luanc_missing_file"))
print(os.remove("luanc_missing_file"))

print(utf8.char(72, 0x20AC, 0x1F600))
-- Many code points: the result buffer must grow with the argument count
-- (Quality Lab QA-029: a fixed 8-byte buffer smashed the stack here).
print(utf8.char(0x41, 0x42, 0x43, 0x44, 0x7F, 0x80, 0x7FF, 0x800, 0xFFFF, 0x10000, 0x10FFFF))
print(utf8.char())
print(#utf8.char(0x10FFFF, 0x10FFFF, 0x10FFFF, 0x10FFFF, 0x10FFFF))
local s = "h\195\169llo w\195\182rld"
print(utf8.len(s))
print(utf8.len("h\255x"))
for p, c in utf8.codes(s) do if p <= 6 then print(p, c) end end
print(utf8.codepoint(s, 1, 3))
print(utf8.offset(s, 2), utf8.offset(s, -1), utf8.offset(s, 0, 2))

print(os.date("!%Y", 0))
print(os.difftime(100, 40))
print(os.execute("exit 0"))
print(os.execute("exit 3"))

-- loadfile skips a leading '#' line; load does not (like the reference)
local spath = os.tmpname()
local sf = assert(io.open(spath, "wb"))
assert(sf:write("#!/usr/bin/env lua\nreturn 40 + 2\n"))
assert(sf:close())
print(loadfile(spath)())
print(load("#!/usr/bin/env lua\nreturn 1"))
print(os.remove(spath))
-- dofile of a missing file reports the open failure, never crashes
local okd, errd = pcall(dofile, "/nonexistent/luanc-missing.lua")
print(okd, tostring(errd):match("cannot open") ~= nil)
