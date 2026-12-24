local s = "Hello, World"
print(#s, s:len(), s:sub(1, 5), s:sub(-5), s:sub(8, -2))
print(s:upper(), s:lower(), s:reverse())
print(("ab"):rep(3), ("ab"):rep(3, "-"))
print(string.byte("A"), string.byte("ABC", 1, 3))
print(string.char(65, 66, 67))
print(string.format("%d %5.2f %s %x %o %c %%", 42, 3.14159, "hi", 255, 8, 65))
print(string.format("%-6s|%06d|%+d", "ab", 42, 7))
print(1 .. 2, 1.5 .. "x", "a" .. "b")
local parts = {}
for i = 1, #s do parts[#parts + 1] = s:sub(i, i) end
print(table.concat(parts, "."))
local long = [==[
line one
line two]==]
print(#long, long:sub(1, 20))
print(("x"):byte(), ("\65\66"):upper())
print(string.format("%q", 'he said "hi"\n'))
-- %q of non-strings keeps the type: numbers load back as numbers.
print(string.format("%q %q %q %q", 1.5, 42, true, nil))
print(string.format("%q", math.mininteger))
print(string.format("%q %q", 1/0, -1/0))
print(string.format("%q", "\1a"), string.format("%q", "\1" .. "2"))
-- format must handle values longer than any internal buffer
local big = string.rep("ab", 500)
local f = string.format("<%s>", big)
print(#f, f == "<" .. big .. ">")
print(string.format("%s|%s", big, "tail") == big .. "|tail")
