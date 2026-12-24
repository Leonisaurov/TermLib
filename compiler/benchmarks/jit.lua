-- Direct native backend / Native Dynamic benchmark comparison.
--
--   lua5.4 compiler/benchmarks/jit.lua [pattern] [--runs=N]
--
-- Columns:
--   lua/jit      PUC Lua and LuaJIT running the benchmark file directly
--   aot          LuaNC C backend executable (driver -O1)
--   dyn-c        Native Dynamic with the C-toolchain fallback, warm cache
--   dyn-jit      Native Dynamic with the direct backend (in-process JIT),
--                warm execution after loading/compiling the chunk
--
-- External columns are median process wall time in ms; dyn-jit/dyn-c use
-- the benchmark body's own CPU time (os.clock) on a warm loaded chunk, so
-- startup and chunk compilation are excluded.  Cold chunk load/compile
-- latency is measured separately.  Environment-dependent measurements, not
-- promises.

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
if here:sub(1, 1) ~= "/" then
  local pwd = io.popen("pwd"):read("*l")
  here = (pwd or ".") .. "/" .. here
end
local root = here .. "/.."
package.path = here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path
local driver = require("luanc.driver")
local backend = require("luanc.backend.c")

local filter, runs = nil, 3
for _, a in ipairs(arg or {}) do
  local n = a:match("^%-%-runs=(%d+)$")
  if n then runs = tonumber(n) elseif a:sub(1, 2) ~= "--" then filter = a end
end
if runs < 1 then runs = 1 end
local ref = os.getenv("LUA") or "lua5.4"
local hostlua = ref
local cc = os.getenv("CC") or "cc"

local function sh(cmd)
  local p = io.popen(cmd .. " 2>/dev/null")
  if not p then return "" end
  local s = p:read("*a")
  p:close()
  return (s:gsub("%s+$", ""))
end
local function exists(cmd)
  return os.execute("command -v " .. cmd .. " >/dev/null 2>&1") == true
end
local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function now_ns()
  local p = io.popen("date +%s%N")
  local s = p:read("*l"); p:close()
  return tonumber(s) or os.time() * 1e9
end
local function tmo(seconds) return "timeout " .. tostring(seconds) .. " " end
local function wall(cmd, envprefix, timeout)
  local full = (envprefix or "") .. cmd .. " >/dev/null 2>&1"
  local t0 = now_ns()
  local ok = os.execute((timeout and tmo(timeout) or "") .. full)
  local dt = (now_ns() - t0) / 1e6
  if not (ok == true or ok == 0) then error("benchmark failed: " .. full, 0) end
  return dt
end
local function median(fn)
  local xs = {}
  for i = 1, runs do xs[i] = fn() end
  table.sort(xs)
  return xs[math.ceil(#xs / 2)]
end
local function internal_once(cmd, pattern)
  local p = io.popen(cmd .. " 2>&1 >/dev/null")
  local out = p:read("*a"); p:close()
  local v = tonumber(out:match(pattern) or "")
  if not v then error("cannot parse benchmark output: " .. out, 0) end
  return v
end
local function med_internal(cmd, pattern)
  local xs = {}
  for i = 1, runs do xs[i] = internal_once(cmd, pattern) end
  table.sort(xs)
  return xs[math.ceil(#xs / 2)]
end

local base = os.getenv("TMPDIR") or "/tmp"
local work = string.format("%s/luanc-jitbench-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
assert(os.execute("mkdir -p " .. q(work)) == true or true)

-- Build the direct-backend fast compiler module once (development override;
-- the normal path builds the same module through LUANC_BIN).
local fastlib = work .. "/fastlib.so"
local rt = root .. "/src/luanc/backend/c/runtime"
local fl_cmd = string.format(
  "LUANC_RUNTIME_DIR=%s CC=%s %s %s compile %s --root %s --aot=dynamic --emit=dynamic -O2 -o %s >/dev/null 2>&1",
  q(rt), q(cc), q(hostlua), q(root .. "/tools/luanc.lua"), q(root .. "/src/luanc/backend/x64/fastlib.lua"),
  q(root .. "/src"), q(fastlib))
if not os.execute(fl_cmd) then error("cannot build fastlib", 0) end

-- Compile the dynamic benchmark host.
local hostsrc = assert(io.open(here .. "/dynamic_host.lua", "rb")):read("*a")
local dynhost = work .. "/dynamic_host"
do
  local function read_module(name)
    local rel = name:gsub("%.", "/")
    for _, cand in ipairs({ root .. "/src/" .. rel .. ".lua", root .. "/src/" .. rel .. "/init.lua" }) do
      local f = io.open(cand, "rb")
      if f then local s = f:read("*a"); f:close(); return s, "@" .. cand end
    end
  end
  local r = driver.compile_project(hostsrc, "@" .. here .. "/dynamic_host.lua", {
    emit = "exe", output = dynhost, optimize = 1, mode = "dynamic",
    read_module = read_module,
    backend = function(l, o) return backend.compile(l, o) end,
  })
  assert(r.stage == "exe")
end

local names = {}
for _, name in ipairs({ "fib", "loop", "table", "string", "closures", "concat",
                       "gc", "coroutines", "parse" }) do
  if not filter or name:find(filter, 1, true) then names[#names + 1] = name end
end

local meta = {
  commit = sh("git rev-parse --short HEAD"),
  host = sh("uname -srm"),
  cpus = sh("nproc"),
  cc = sh("cc --version | head -1"),
  lua = sh(ref .. " -v"),
  jit = exists("luajit") and sh("luajit -v") or "-",
}
print("LuaNC direct JIT benchmark report")
print(string.format("  commit: %s   host: %s (%s cpus)", meta.commit ~= "" and meta.commit or "unknown", meta.host, meta.cpus))
print(string.format("  cc: %s", meta.cc))
print(string.format("  reference: %s   luajit: %s   runs: %d", meta.lua, meta.jit, runs))
print("")
print(string.format("%-10s %9s %9s %9s %9s %9s %8s %8s",
  "bench", "lua", "jit", "aot", "dyn-c", "dyn-jit", "jload", "csize"))

local totals = { lua = 0, jit = 0, aot = 0, c = 0, jitn = 0 }
for _, name in ipairs(names) do
  local file = here .. "/" .. name .. ".lua"
  local source = assert(io.open(file, "rb")):read("*a")
  local lua_ms = median(function() return wall(ref .. " " .. q(file), nil, 120) end)
  local luajit_ms = exists("luajit") and median(function() return wall("luajit " .. q(file), nil, 120) end) or nil
  -- C backend AOT executable
  local exe = work .. "/" .. name .. "_aot"
  driver.compile_project(source, "@" .. file, {
    emit = "exe", output = exe, optimize = 1,
    read_module = function() return nil end,
    backend = function(l, o) return backend.compile(l, o) end,
  })
  local aot_ms = median(function() return wall(q(exe), nil, 120) end)
  local aot_size = tonumber(sh("wc -c < " .. q(exe))) or 0
  -- Direct JIT dynamic: fresh memory-only cache, measure load (compile) and warm run.
  local jitenv = string.format("LUANC_FASTLIB=%s LUANC_DYNCACHE=%s LUANC_DYNCACHE_BUDGET=0 XDG_CACHE_HOME=%s BENCH_FILE=%s ",
    q(fastlib), q(work .. "/cache_jit_" .. name), q(work .. "/xdg"), q(file))
  local jit_cmd = jitenv .. q(dynhost)
  local jit_run = med_internal(jit_cmd, "run_ms (%d+%.?%d*)")
  local jit_load = med_internal(jit_cmd, "load_ms (%d+%.?%d*)")
  local jit_blob_size = 0
  -- C-toolchain dynamic fallback: prewarm its chunk cache once, then warm runs.
  local cenv = string.format(
    "LUANC_JIT=0 LUANC_BIN=%s LUANC_DYNCACHE=%s XDG_CACHE_HOME=%s BENCH_FILE=%s ",
    q(hostlua .. " " .. root .. "/tools/luanc.lua"), q(work .. "/cache_c_" .. name), q(work .. "/xdg"), q(file))
  local c_cmd = cenv .. q(dynhost)
  os.execute(c_cmd .. " >/dev/null 2>&1")
  local c_run = med_internal(c_cmd, "run_ms (%d+%.?%d*)")
  local c_load = med_internal(c_cmd, "load_ms (%d+%.?%d*)")
  print(string.format("%-10s %9.1f %9s %9.1f %9.1f %9.1f %8.1f %8d",
    name, lua_ms,
    luajit_ms and string.format("%.1f", luajit_ms) or "-",
    aot_ms, c_run, jit_run, jit_load, aot_size))
  totals.lua = totals.lua + lua_ms
  totals.jit = totals.jit + (luajit_ms or 0)
  totals.aot = totals.aot + aot_ms
  totals.c = totals.c + c_run
  totals.jitn = totals.jitn + jit_run
end
print("")
print(string.format("%-10s %9.1f %9.1f %9.1f %9.1f %9.1f",
  "total", totals.lua, totals.jit, totals.aot, totals.c, totals.jitn))

-- Cold compile/load latency on one unique chunk.  The direct JIT uses a
-- memory-only cache; the C fallback uses a fresh cache directory per run so
-- the external compiler is really invoked.
local one = work .. "/unique.lua"
local f = assert(io.open(one, "w"))
f:write("local t = {} for i = 1, 100 do t[i] = i * 3 end return t[50]\n")
f:close()
local function cold_load(mode)
  local xs = {}
  for i = 1, runs do
    local cmd
    if mode == "jit" then
      cmd = string.format("LUANC_FASTLIB=%s LUANC_DYNCACHE=%s LUANC_DYNCACHE_BUDGET=0 XDG_CACHE_HOME=%s BENCH_FILE=%s %s",
        q(fastlib), q(work .. "/cache_cold_j_" .. i), q(work .. "/xdg"), q(one), q(dynhost))
    else
      cmd = string.format("LUANC_JIT=0 LUANC_BIN=%s LUANC_DYNCACHE=%s XDG_CACHE_HOME=%s BENCH_FILE=%s %s",
        q(hostlua .. " " .. root .. "/tools/luanc.lua"), q(work .. "/cache_cold_c_" .. i),
        q(work .. "/xdg"), q(one), q(dynhost))
    end
    xs[i] = internal_once(cmd, "load_ms (%d+%.?%d*)")
  end
  table.sort(xs)
  return xs[math.ceil(#xs / 2)]
end
local jload_ms = cold_load("jit")
local startup_ms = median(function() return wall("BENCH_SKIP=1 " .. q(dynhost)) end)
local function cold_c_wall()
  local xs = {}
  for i = 1, runs do
    local cmd = string.format("LUANC_JIT=0 LUANC_BIN=%s LUANC_DYNCACHE=%s XDG_CACHE_HOME=%s BENCH_FILE=%s %s",
      q(hostlua .. " " .. root .. "/tools/luanc.lua"), q(work .. "/cache_cold_c_" .. i),
      q(work .. "/xdg"), q(one), q(dynhost))
    xs[i] = wall(cmd)
  end
  table.sort(xs)
  return xs[math.ceil(#xs / 2)]
end
local c_cold_ms = math.max(0, cold_c_wall() - startup_ms)
print(string.format("startup (dynamic host, no load): %.2f ms; cold unique chunk: direct-jit=%.3f ms (load CPU)  c-fallback=%.2f ms (wall incl. compiler, startup subtracted)",
  startup_ms, jload_ms, c_cold_ms))
os.execute("rm -rf " .. q(work))
