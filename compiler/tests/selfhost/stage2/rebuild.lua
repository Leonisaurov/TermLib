-- Stage-2/3 rebuild driver (NC8, G3.2).
--
-- This program is the compiler: it reads a Lua program on stdin and
-- writes a native executable (mode "exe", default) or the generated C
-- (mode "c") to the path in arg[1] (for "c" it goes to stdout).
--
-- It resolves required modules from the real source tree at run time, so
-- a natively compiled copy of it can rebuild the whole compiler from
-- sources: stage 0 (PUC Lua) builds stage 1, stage 1 builds stage 2,
-- stage 2 builds stage 3, and the artifacts of stage 2 and stage 3 must
-- be identical because they are the same compiler.
--
-- usage: rebuild.lua <output> [exe|c] < program.lua
--   LUANC_SRC       compiler source root (default: compiler/src)
--   LUANC_RUNTIME_DIR  C runtime sources (needed to link executables)

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")

local output = arg and arg[1] or "a.out"
local mode = arg and arg[2] or "exe"
local srcdir = os.getenv("LUANC_SRC") or "compiler/src"

local function read_module(name)
  local rel = name:gsub("%.", "/")
  for _, cand in ipairs({ srcdir .. "/" .. rel .. ".lua", srcdir .. "/" .. rel .. "/init.lua" }) do
    local f = io.open(cand, "rb")
    if f then
      local src = f:read("*a")
      f:close()
      return src, "@" .. cand
    end
  end
  return nil
end

local src = io.read("*a") or ""
local result = driver.compile_project(src, "@rebuild.lua", {
  emit = mode,
  output = output,
  optimize = 1,
  read_module = read_module,
  backend = function(lowered, o) return backend.compile(lowered, o) end,
})
if result.stage == "c" then
  io.write(result.code)
elseif result.stage == "exe" then
  io.stderr:write("rebuild: wrote " .. result.path .. "\n")
end
