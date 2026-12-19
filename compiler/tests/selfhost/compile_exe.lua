-- Stage-1 end to end: this native executable is the compiler.  It reads
-- a Lua program on stdin, compiles it with the real frontend, optimizer
-- and C backend (invoking the system C compiler), runs the produced
-- executable and prints its output.  The interpreted run does exactly
-- the same, so their outputs must match byte for byte.
local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local src = io.read("*a")
local exe = os.tmpname()
local result = driver.compile_project(src, "@stdin.lua", {
  emit = "exe", output = exe, optimize = 1,
  read_module = function() return nil end,
  backend = function(lowered, o) return backend.compile(lowered, o) end,
})
assert(result.stage == "exe", "compilation failed")
local outfile = os.tmpname()
os.execute("'" .. exe .. "' > '" .. outfile .. "' 2>/dev/null")
local of = assert(io.open(outfile, "rb"))
io.write(of:read("*a"))
of:close()
os.remove(exe)
os.remove(outfile)
