-- Aggregate a LUANC_DYNPROFILE log (see compiler/src/luanc/profile.lua).
--
--   lua compiler/tools/dynprofile.lua <log>
--
-- Phases written by the loader (wall time, one line per load):
--   dyn phase=cache|compile|dlopen|open us=... key=... [hit=|ok=]
-- Phases written by the compiler process (CPU time) and the C toolchain
-- (wall time): front phase=frontend|lower|optimize|backend|cc|link us=...
--
-- A `compile` sample is the whole compiler subprocess, so it contains the
-- `front` samples of that process; the difference is Lua startup, module
-- loading and the shell layers.

local path = arg and arg[1]
if not path then
  io.stderr:write("usage: lua compiler/tools/dynprofile.lua <log>\n")
  os.exit(2)
end

local function newstat()
  return { n = 0, us = 0, min = math.huge, max = 0 }
end

local function add(st, us)
  st.n = st.n + 1
  st.us = st.us + us
  if us < st.min then st.min = us end
  if us > st.max then st.max = us end
end

local stats = {}
local loads = { miss = 0, hit = 0 }
local n = 0
for line in io.lines(path) do
  n = n + 1
  local kind, phase, us = line:match("^(%a+) phase=(%S+) us=(%d+)")
  if kind and phase then
    local key = kind .. ":" .. phase
    stats[key] = stats[key] or newstat()
    add(stats[key], tonumber(us))
    if kind == "dyn" and phase == "cache" then
      if line:match("hit=1") then loads.hit = loads.hit + 1
      elseif line:match("hit=0") then loads.miss = loads.miss + 1 end
    end
  end
end

print("samples: " .. n .. "  loads: " .. loads.miss .. " miss, " .. loads.hit .. " hit")
print(string.format("%-18s %6s %12s %10s %10s %10s", "phase", "n", "total_ms", "mean_ms", "min_ms", "max_ms"))
local keys = {}
for k in pairs(stats) do keys[#keys + 1] = k end
table.sort(keys)
for _, k in ipairs(keys) do
  local st = stats[k]
  print(string.format("%-18s %6d %12.1f %10.3f %10.3f %10.3f",
    k, st.n, st.us / 1000, st.us / st.n / 1000, st.min / 1000, st.max / 1000))
end
