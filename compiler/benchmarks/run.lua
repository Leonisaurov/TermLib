-- Benchmark harness: LuaNC (several optimization levels) vs PUC Lua and
-- LuaJIT, with medians, dispersion, compile time, startup, executable
-- size and peak memory.
--
-- These numbers are environment-dependent and are NOT promises or
-- compatibility evidence; they exist to compare representations and to
-- detect regressions.  Run from anywhere:
--
--   lua5.4 compiler/benchmarks/run.lua [pattern] [--runs=N] [--levels=0,1,2]
--
-- CC selects the C compiler (default cc), LUA the reference interpreter
-- (default lua5.4).  LuaJIT is measured when available.

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")

local filter, runs, levels = nil, 1, { 0, 1, 2 }
for _, a in ipairs(arg or {}) do
  local n = a:match("^%-%-runs=(%d+)$")
  local l = a:match("^%-%-levels=([%d,]+)$")
  if n then runs = tonumber(n)
  elseif l then
    levels = {}
    for x in l:gmatch("%d+") do levels[#levels + 1] = tonumber(x) end
  elseif a:sub(1, 2) ~= "--" then filter = a end
end
if runs < 1 then runs = 1 end

local ref = os.getenv("LUA") or "lua5.4"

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

local function shquote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function now_ns()
  local p = io.popen("date +%s%N 2>/dev/null")
  local s = p:read("*l")
  p:close()
  return tonumber(s) or (os.time() * 1e9)
end

local function run_once(cmd)
  local t0 = now_ns()
  local ok = os.execute(cmd .. " >/dev/null 2>&1")
  local dt = (now_ns() - t0) / 1e6
  if not (ok == true or ok == 0) then error("benchmark failed: " .. cmd, 0) end
  return dt
end

-- median and relative spread (max-min)/median
local function measure(cmd)
  local xs = {}
  for i = 1, runs do xs[i] = run_once(cmd) end
  table.sort(xs)
  local med = xs[math.ceil(#xs / 2)]
  local spread = med > 0 and (xs[#xs] - xs[1]) / med * 100 or 0
  return med, spread
end

-- Peak resident memory (KB) by polling VmHWM; nil when /proc is absent.
local function peak_rss(cmd)
  if not exists("bash") then return nil end
  local script = os.tmpname()
  local f = assert(io.open(script, "w"))
  f:write([=[
#!/bin/sh
sh -c "$1" >/dev/null 2>&1 &
pid=$!
peak=0
while kill -0 $pid 2>/dev/null; do
  v=$(sed -n 's/^VmHWM:[[:space:]]*\([0-9]*\).*/\1/p' /proc/$pid/status 2>/dev/null)
  [ -n "$v" ] && peak=$v
  sleep 0.005
done
wait $pid
echo $peak
]=])
  f:close()
  local result = sh("bash " .. shquote(script) .. " " .. shquote(cmd))
  os.remove(script)
  return tonumber(result)
end

local meta = {
  commit = sh("git rev-parse --short HEAD"),
  host = sh("uname -srm"),
  cpus = sh("nproc"),
  cc = sh("cc --version | head -1"),
  lua = sh(ref .. " -v"),
  jit = exists("luajit") and sh("luajit -v") or "-",
}

local base = os.getenv("TMPDIR") or "/tmp"
local work = string.format("%s/luanc-bench-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
assert(os.execute("mkdir -p " .. shquote(work)) == true or true)

local names = {}
for _, name in ipairs({ "fib", "loop", "table", "string", "closures", "concat", "gc",
                       "coroutines", "parse", "compile", "files" }) do
  if not filter or name:find(filter, 1, true) then names[#names + 1] = name end
end

print("LuaNC benchmark report")
print(string.format("  commit: %s   host: %s (%s cpus)", meta.commit ~= "" and meta.commit or "unknown", meta.host, meta.cpus))
print(string.format("  cc: %s", meta.cc))
print(string.format("  reference: %s   luajit: %s", meta.lua, meta.jit))
print(string.format("  runs per cell: %d (median; spread = (max-min)/median)", runs))
print("")

-- compile every program at every level first
local exe = {}
local compile_ms, exe_bytes = {}, {}
-- Some benchmark programs exercise the compiler itself: their requires of
-- luanc.* modules are resolved from the source tree at compile time (the
-- native executable then contains them; the reference run finds them via
-- package.path).
local srcroot = here .. "/../src"
local function read_module(name)
  local rel = name:gsub("%.", "/")
  for _, cand in ipairs({ srcroot .. "/" .. rel .. ".lua", srcroot .. "/" .. rel .. "/init.lua" }) do
    local f = io.open(cand, "rb")
    if f then
      local s = f:read("*a")
      f:close()
      return s, "@" .. cand
    end
  end
  return nil
end
for _, name in ipairs(names) do
  local file = here .. "/" .. name .. ".lua"
  local source = assert(io.open(file, "rb")):read("*a")
  exe[name] = {}
  for _, level in ipairs(levels) do
    local path = string.format("%s/%s_O%d", work, name, level)
    local t0 = now_ns()
    driver.compile_project(source, "@" .. file, {
      emit = "exe", output = path, optimize = level,
      read_module = read_module,
      backend = function(lowered, o) return backend.compile(lowered, o) end,
    })
    local dt = (now_ns() - t0) / 1e6
    exe[name][level] = path
    compile_ms[level] = (compile_ms[level] or 0) + dt
    exe_bytes[level] = (exe_bytes[level] or 0) + (tonumber(sh("wc -c < " .. shquote(path))) or 0)
  end
end

local header = string.format("%-10s %9s %9s", "bench", "lua(ms)", "jit(ms)")
for _, level in ipairs(levels) do header = header .. string.format(" %9s", "-O" .. level) end
header = header .. "   O1 vs lua"
print(header)

local function cell(ms, spread)
  if not ms then return string.format("%9s", "-") end
  return string.format("%7.1f%s", ms, spread > 10 and "!" or " ")
end

local summary = { lua = 0, jit = 0, native = {} }
for _, name in ipairs(names) do
  local file = here .. "/" .. name .. ".lua"
  local lua_ms, lua_sp = measure(ref .. " " .. shquote(file))
  local jit_ms, jit_sp = nil, 0
  if exists("luajit") then jit_ms, jit_sp = measure("luajit " .. shquote(file)) end
  local line = string.format("%-10s %s %s", name, cell(lua_ms, lua_sp), cell(jit_ms, jit_sp))
  local native = {}
  for _, level in ipairs(levels) do
    native[level] = measure(shquote(exe[name][level]))
    line = line .. " " .. cell(native[level], 0)
  end
  local best = native[levels[1]]
  for _, level in ipairs(levels) do if native[level] < best then best = native[level] end end
  line = line .. string.format("   %6.2fx", lua_ms > 0 and lua_ms / best or 0)
  print(line)
  summary.lua = summary.lua + lua_ms
  summary.jit = summary.jit + (jit_ms or 0)
  for _, level in ipairs(levels) do
    summary.native[level] = (summary.native[level] or 0) + native[level]
  end
end

print("")
local total_line = string.format("%-10s %9.1f %9.1f", "total", summary.lua, summary.jit)
for _, level in ipairs(levels) do total_line = total_line .. string.format(" %9.1f", summary.native[level] or 0) end
print(total_line)

-- extra measurements: startup, compile time, size, peak memory
local startup_file = work .. "/startup.lua"
do
  local f = assert(io.open(startup_file, "w"))
  f:write("return 1\n")
  f:close()
end
driver.compile_project(assert(io.open(startup_file, "rb")):read("*a"), "@startup.lua", {
  emit = "exe", output = work .. "/startup", optimize = 1,
  read_module = function() return nil end,
  backend = function(lowered, o) return backend.compile(lowered, o) end,
})
local st_lua = measure(ref .. " " .. shquote(startup_file))
local st_nat = measure(shquote(work .. "/startup"))
local st_jit = exists("luajit") and measure("luajit " .. shquote(startup_file)) or nil

print("")
print(string.format("startup (empty program): lua=%.1fms jit=%s native=%.1fms",
  st_lua, st_jit and string.format("%.1fms", st_jit) or "-", st_nat))
local compile_line = "compile time per program (median of all):"
for _, level in ipairs(levels) do
  compile_line = compile_line .. string.format(" O%d=%.0fms", level, (compile_ms[level] or 0) / math.max(#names, 1))
end
print(compile_line)
local size_line = "executable size (sum):"
for _, level in ipairs(levels) do size_line = size_line .. string.format(" O%d=%dB", level, exe_bytes[level] or 0) end
print(size_line)
if #names > 0 then
  local first = names[1]
  local rss_lua = peak_rss(ref .. " " .. here .. "/" .. first .. ".lua")
  local rss_nat = peak_rss(shquote(exe[first][levels[1]]))
  print(string.format("peak RSS on %s: lua=%sKB native(O%d)=%sKB",
    first, rss_lua and tostring(rss_lua) or "?", levels[1], rss_nat and tostring(rss_nat) or "?"))
end

os.execute("rm -rf " .. shquote(work))
