-- A minimal first-use check for the Native Dynamic compiler closure.
-- The syntax error forces fastlib.lua's diagnostics upvalue to be read after
-- lnc_jit_get_compiler has inserted the newly loaded closure in the registry.
local bad_source = "local " .. "="
local bad, message = load(bad_source, "=fastlib-gc-bad")
assert(bad == nil and type(message) == "string")
local good_source = "return " .. tostring(42)
local good = assert(load(good_source, "=fastlib-gc-good"))
assert(good() == 42)
local reader_source = "return " .. tostring(43)
local reader_done = false
local reader_chunk = assert(load(function()
  if reader_done then return nil end
  reader_done = true
  return reader_source:sub(1)
end))
assert(reader_chunk() == 43)
local path = (os.getenv("TMPDIR") or "/tmp") .. "/luanc-fastlib-gc-source.lua"
local file = assert(io.open(path, "wb"))
assert(file:write("#!/usr/bin/env lua\nreturn 44\n"))
assert(file:close())
local file_chunk, file_error = loadfile(path)
assert(file_chunk, file_error)
assert(file_chunk() == 44)
assert(dofile(path) == 44)
assert(os.remove(path))
print("fastlib diagnostics closure retained")
