-- Interop artifact audit.
--
-- Proves that an executable using native C modules still contains no Lua
-- interpreter, no LuaJIT and no bytecode:
--   1. no Lua library in ldd;
--   2. no UNDEFINED lua symbols (the adapter must provide all of them);
--   3. no PUC internal VM symbols (luaV_, luaD_, luaU_, ...) nor LuaJIT;
--   4. the adapter's C API symbols are defined in the artifact itself;
--   5. no Lua bytecode signature in the binary;
--   6. the AOT-compiled functions appear as real code in objdump;
--   7. it runs correctly from an empty environment.
--
-- usage: lua5.4 compiler/interop/tools/interop_audit.lua

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local root = here .. "/.."
local src = here .. "/../../src"
package.path = src .. "/?.lua;" .. src .. "/?/init.lua;" .. package.path

require("luanc.backend.c.emit").runtime_dir = src .. "/luanc/backend/c/runtime"

local driver = require("luanc.driver")

local base = os.getenv("LUANC_INTEROP_TMP")
if not base then
  local f = io.open("/data/home/Develop/.tmp", "r")
  if f then f:close(); base = "/data/home/Develop/.tmp" end
end
base = base or os.getenv("TMPDIR") or "/tmp"
local work = string.format("%s/luanc-interop-audit-%d", base:gsub("/+$", ""), os.time())
assert(os.execute("mkdir -p '" .. work .. "'") == true or os.execute("mkdir -p '" .. work .. "'") == 0)

local failures = 0
local function check(name, ok, detail)
  if ok then
    print(string.format("[ok]   %s", name))
  else
    failures = failures + 1
    print(string.format("[FAIL] %s%s", name, detail and (": " .. tostring(detail)) or ""))
  end
end

local function capture(cmd)
  local p = io.popen(cmd .. " 2>/dev/null")
  if not p then return "" end
  local s = p:read("*a")
  p:close()
  return s
end

local function readfile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local d = f:read("*a")
  f:close()
  return d
end

local exe = work .. "/hello_native"
local ok, res = pcall(driver.compile_manifest, root .. "/examples/hello_native/luanc.project.lua", {
  loader = load, output = exe, cache = false,
})
check("interop example compiles", ok and readfile(exe) ~= nil, ok and nil or res)
if not ok then os.exit(1) end

-- 1. dynamic dependencies
local ldd = capture("ldd '" .. exe .. "'")
check("no Lua library in ldd", not ldd:lower():find("lua", 1, true), ldd)

-- 2. and 3. symbols
local symbols = capture("nm '" .. exe .. "'")
local undefined, internal, jit = {}, {}, {}
for line in symbols:gmatch("[^\n]+") do
  local kind, sym = line:match("^%s*(%a)%s+([%a_][%w_]*)$")
  if not kind then
    -- nm format "0000000000000000 T lua_pushnumber"
    local k, s = line:match("^%x+%s+(%a)%s+([%a_][%w_]*)$")
    kind, sym = k, s
  end
  if sym then
    if kind == "U" and (sym:find("^lua") or sym:find("^luaL")) then
      undefined[#undefined + 1] = sym
    end
    if sym:match("^lua[VDUFHCGOSTXMY]_") or sym:match("^luaJIT") or sym:match("^lj_") then
      internal[#internal + 1] = sym
    end
  end
end
check("no undefined Lua symbols (the SDK provides them)", #undefined == 0,
  table.concat(undefined, ", "))
check("no PUC internal VM symbols and no LuaJIT", #internal == 0,
  table.concat(internal, ", "))

-- 4. the adapter's symbols are defined here
local defined_api = 0
for line in symbols:gmatch("[^\n]+") do
  local sym = line:match("^%x+%s+[TtWw]%s+([%a_][%w_]*)$")
  if sym and (sym == "lua_pushnumber" or sym == "lua_pcall" or sym == "luaL_newstate") then
    defined_api = defined_api + 1
  end
end
check("the C API symbols are defined by the artifact", defined_api >= 2,
  "only " .. defined_api .. " of the sampled adapter symbols")

-- 5. no bytecode
local binary = readfile(exe) or ""
check("no Lua bytecode signature", not binary:find("\27Lua", 1, true))
check("no embedded Lua source marker", not binary:find("local hello = require", 1, true))

-- 6. real compiled code
local disasm = capture("objdump -d '" .. exe .. "'")
local fnlabels = 0
for _ in disasm:gmatch("<lnc_fn%d+>:") do fnlabels = fnlabels + 1 end
check("compiled functions are machine code", fnlabels > 0,
  "no lnc_fn label in objdump")

-- 7. runs with an empty environment
local out = work .. "/out.txt"
os.execute(string.format("env -i '%s' > '%s' 2>'%s'", exe, out, work .. "/err.txt"))
local text = readfile(out) or ""
check("runs with an empty environment", text:find("join:%s+a%-b%-c") ~= nil, text)

os.execute("rm -rf '" .. work .. "'")
print("")
if failures == 0 then
  print("interop audit passed")
else
  print(failures .. " check(s) failed")
end
os.exit(failures == 0 and 0 or 1)
