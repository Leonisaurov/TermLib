-- Stage-1 self-compilation check: the whole compiler frontend, optimizer
-- and C generator as a native program.  Reads Lua source from stdin and
-- prints the generated C translation unit (no C compiler is invoked).
local driver = require("luanc.driver")
local cemit = require("luanc.backend.c.emit")
local src = io.read("*a")
local result = driver.compile_string(src, "input.lua", {
  emit = "c",
  backend = function(lowered, opts)
    return { stage = "c", code = cemit.emit(lowered, opts), ir = lowered }
  end,
})
io.write(result.code)
