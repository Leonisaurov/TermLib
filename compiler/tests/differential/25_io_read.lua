-- io.read semantics: zero counts, multiple formats, partial reads, pipes,
-- io.lines, fractional counts and read errors, compared with the reference.
local path = os.tmpname()
local f = assert(io.open(path, "wb"))
f:write("abcd\nsecond line\n12 34\n")
f:close()

local r = assert(io.open(path, "rb"))
print("zero with data", r:read(0))
print("char", r:read(1))
print("two", r:read(2))
print("multi", r:read(1, "l"))
print("partial", r:read(100))
print("eof", r:read(100))
print("zero at eof", r:read(0))
r:seek("set", 0)
print("all then eof", #r:read("a"), r:read("a"), r:read(0))
r:seek("set", 0)
print("numbers", r:read("n"), r:read("n"), r:read("n"))
print("number at eof", r:read("n"))
r:close()

-- argument errors: compared as ok plus error kind (the exact message wording
-- of argument errors is not a compatibility contract)
local function try(...)
  local ok, err = pcall(...)
  return ok, type(err)
end
local r2 = assert(io.open(path, "rb"))
print("2.0", r2:read(2.0))
print("2.5", try(r2.read, r2, 2.5))
print("neg", try(r2.read, r2, -1))
print("bad fmt", try(r2.read, r2, "x"))
r2:close()

-- io.lines with formats, and a missing file
local n = 0
for a, b in io.lines(path, 2, "l") do n = n + 1 end
print("lines", n)
print(try(io.lines, path .. ".missing"))

-- a pipe is a file too
local p = assert(io.popen("printf 'x\\ny\\n'"))
print("pipe", p:read("l"), p:read("l"), p:read("l"))
print("pipe close", p:close())

-- reading a write-only file is an error, not nil at EOF
local w = assert(io.open(path, "w"))
local ok, msg, code = w:read(1)
print("write-only", ok, msg ~= nil, type(code))
-- the default read (no formats) reports the error the same way
io.input(w)
local a, b, c = io.read()
print("default read error", a, b ~= nil, type(c))
io.input(io.stdin)
w:close()

os.remove(path)
