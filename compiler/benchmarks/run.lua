-- Benchmark harness: compiled vs interpreted vs LuaJIT.
--
-- These numbers are environment-dependent and are NOT promises or
-- compatibility evidence; they exist to compare representations and to
-- detect regressions.  Run from anywhere:
--
--   lua5.4 compiler/benchmarks/run.lua [name] [--runs=N]
--
-- CC selects the C compiler (default cc), LUA the reference interpreter
-- (default lua5.4).  LuaJIT is measured when available.
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")

local filter, runs = nil, 1
for _, a in ipairs(arg or {}) do
  local n = a:match("^%-%-runs=(%d+)$")
  if n then runs = tonumber(n) elseif a:sub(1, 2) ~= "--" then filter = a end
end

local ref = os.getenv("LUA") or "lua5.4"
local function exists(cmd)
  return (os.execute("command -v " .. cmd .. " >/dev/null 2>&1")) == true
end

local function now_ns()
  local p = io.popen("date +%s%N 2>/dev/null")
  local s = p:read("*l")
  p:close()
  return tonumber(s) or (os.time() * 1e9)
end

local function run_once(cmd)
  local t0 = now_ns()
  os.execute(cmd .. " >/dev/null 2>&1")
  return (now_ns() - t0) / 1e6
end

local function median(cmd)
  local times = {}
  for i = 1, runs do times[i] = run_once(cmd) end
  table.sort(times)
  return times[math.ceil(#times / 2)]
end

local base = os.getenv("TMPDIR") or "/tmp"
local work = string.format("%s/luanc-bench-%d", base:gsub("/$", ""), os.time())
os.execute("mkdir -p '" .. work .. "'")

print(string.format("%-10s %10s %10s %10s %10s", "bench", "lua(ms)", "jit(ms)", "native(ms)", "vs lua"))
for _, name in ipairs({ "fib", "loop", "table", "string" }) do
  if not filter or name:find(filter, 1, true) then
    local file = here .. "/" .. name .. ".lua"
    local exe = work .. "/" .. name
    local source = assert(io.open(file, "rb")):read("*a")
    driver.compile_project(source, "@" .. file, {
      emit = "exe", output = exe, optimize = 1,
      read_module = function() return nil end,
      backend = function(lowered, o) return backend.compile(lowered, o) end,
    })
    local lua_ms = median(ref .. " " .. file)
    local jit_ms = exists("luajit") and median("luajit " .. file) or nil
    local nat_ms = median(exe)
    local vs = lua_ms > 0 and (lua_ms / nat_ms) or 0
    print(string.format("%-10s %10.1f %10s %10.1f %9.2fx",
      name, lua_ms, jit_ms and string.format("%.1f", jit_ms) or "-", nat_ms, vs))
  end
end
os.execute("rm -rf '" .. work .. "'")
