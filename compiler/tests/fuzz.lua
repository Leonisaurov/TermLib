-- Deterministic differential fuzzer (G2.6).
--
-- Generates random but type-safe Lua programs from a fixed seed, then
-- compares the reference interpreter with the native executable on
-- stdout and exit code.  The PRNG is a plain LCG evaluated in doubles, so
-- the same seed produces the same programs on every host and Lua version.
--
-- usage: lua5.4 compiler/tests/fuzz.lua [--seed=N] [--count=M] [--keep]
-- A failing program is kept and printed with its diff.

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/?.lua;" .. here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local T = require("support")

local seed, count, keep = 1, 20, false
for _, a in ipairs(arg or {}) do
  local n = a:match("^%-%-seed=(%d+)$")
  local c = a:match("^%-%-count=(%d+)$")
  if n then seed = tonumber(n)
  elseif c then count = tonumber(c)
  elseif a == "--keep" then keep = true end
end

local state = seed * 7919 + 1
local function nextrand()
  state = (state * 1103515245 + 12345) % 2147483648
  return state
end
local function rnd(n) return nextrand() % n + 1 end
local function pick(list) return list[rnd(#list)] end

-- Programs stay small and terminating: loops have constant bounds and
-- every operation is type-safe by construction.
local function gen_program()
  local lines = {}
  local names = {}         -- numeric variables
  local strs = {}          -- string variables
  local function add(line) lines[#lines + 1] = line end

  for i = 1, 4 do
    add(string.format("local n%d = %d", i, rnd(20)))
    names[#names + 1] = "n" .. i
  end
  add(string.format("local f1 = %d.%d", rnd(9), rnd(9)))
  names[#names + 1] = "f1"
  add('local s1 = "ab"')
  strs[#strs + 1] = "s1"

  local function num_expr(depth)
    local v = pick(names)
    if depth <= 0 or rnd(3) == 1 then return v end
    local op = pick({ "+", "-", "*", "//", "%", "&", "|", "~", "<<", ">>" })
    local rhs = num_expr(depth - 1)
    if op == "//" or op == "%" then rhs = "(" .. rhs .. " % 5 + 1)" end
    if op == "<<" or op == ">>" then rhs = tostring(rnd(5)) end
    return "(" .. v .. " " .. op .. " " .. rhs .. ")"
  end

  for _ = 1, 12 + rnd(10) do
    local what = rnd(9)
    if what == 1 then
      add(string.format("local tmp = %s", num_expr(2)))
      add(string.format("%s = tmp", pick(names)))
    elseif what == 2 then
      add(string.format("if %s < %s then %s = %s + 1 else %s = %s - 1 end",
        num_expr(1), num_expr(1), pick(names), pick(names), pick(names), pick(names)))
    elseif what == 3 then
      add(string.format("for i = 1, %d do %s = %s + i end", rnd(5), pick(names), pick(names)))
    elseif what == 4 then
      add(string.format("local c = %d", rnd(5)))
      add(string.format("while c > 0 do c = c - 1; %s = %s + c end", pick(names), pick(names)))
    elseif what == 5 then
      add("local t = { 10, 20, 30, x = 5 }")
      add(string.format("t[1] = %s", num_expr(1)))
      add(string.format("t[#t + 1] = %s", num_expr(1)))
      add(string.format("%s = t[1] + t.x + #t", pick(names)))
    elseif what == 6 then
      add("local function mf(a, ...) local b = ...; return a + (b or 0), a - 1 end")
      add(string.format("local r1, r2 = mf(%s, %s)", num_expr(1), num_expr(1)))
      add(string.format("%s = r1 + r2", pick(names)))
    elseif what == 7 then
      add(string.format("s1 = s1 .. #%s", pick(strs)))
      add(string.format("%s = %s + #s1", pick(names), pick(names)))
    elseif what == 9 then
      -- coroutine traffic: wrap with yields, and create/resume state
      add(string.format(
        "do local co = coroutine.wrap(function(a) for k = 1, 3 do a = a + k; coroutine.yield(a) end return a end) local acc = %s for v in co do acc = acc + v end %s = acc end",
        num_expr(1), pick(names)))
      add("do local co = coroutine.create(function(x) local a, b = coroutine.yield(x + 1, x + 2) return a * b end)")
      add(string.format("local ok1, y1, y2 = coroutine.resume(co, %s)", num_expr(1)))
      add(string.format("local ok2, z = coroutine.resume(co, %s, %s)", num_expr(1), num_expr(1)))
      add(string.format("if ok1 and ok2 then %s = %s + y1 + y2 + z end", pick(names), pick(names)))
      add("local _, y3 = coroutine.resume(co)")
      add("end")
    else
      add(string.format("do local q = { %s, %s, %s }; %s = q[1] + q[3] end",
        num_expr(1), num_expr(1), num_expr(1), pick(names)))
    end
  end

  add("local out = {")
  for _, n in ipairs(names) do add('  "' .. n .. '=" .. tostring(' .. n .. "),") end
  for _, s in ipairs(strs) do add('  "' .. s .. '=" .. tostring(' .. s .. "),") end
  add("}")
  add('print(table.concat(out, " "))')
  return table.concat(lines, "\n") .. "\n"
end

local ref = os.getenv("LUA") or "lua5.4"
local tmo = T.timeout_prefix(T.timeout_seconds())
local base = os.getenv("TMPDIR") or "/tmp"
local work = string.format("%s/luanc-fuzz-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
assert(T.run("mkdir -p " .. T.shquote(work)), "cannot create " .. work)

local passed, failed = 0, 0
for i = 1, count do
  local src = gen_program()
  local file = string.format("%s/prog_%d.lua", work, i)
  local exe = string.format("%s/prog_%d", work, i)
  T.writefile(file, src)
  local rc, ro, rerr = T.capture(tmo .. ref .. " " .. T.shquote(file),
    work .. "/ref.out", work .. "/ref.err", work .. "/ref.code")
  local ok, err = pcall(function()
    driver.compile_string(src, "@" .. file, {
      emit = "exe", output = exe, optimize = 1,
      backend = function(lowered, o) return backend.compile(lowered, o) end,
    })
  end)
  if not ok then
    failed = failed + 1
    print(string.format("FAIL seed=%d prog=%d compile: %s", seed, i, tostring(err):gsub("\n.*$", "")))
  elseif T.killed(rc) then
    failed = failed + 1
    print(string.format("FAIL seed=%d prog=%d reference exit %s", seed, i, T.exit_label(rc)))
  else
    local ac, ao, aerr = T.capture(tmo .. T.shquote(exe),
      work .. "/act.out", work .. "/act.err", work .. "/act.code")
    local san = T.sanitizer_report(aerr)
    if T.killed(ac) or san or ro ~= (ao or "") or rc ~= ac then
      failed = failed + 1
      print(string.format("FAIL seed=%d prog=%d exit %s/%s%s", seed, i,
        T.exit_label(rc), T.exit_label(ac), san and (" sanitizer=" .. san) or ""))
      print("--- program")
      io.write(src)
      print("--- ref: " .. tostring(ro))
      print("--- got: " .. tostring(ao))
      print("--- stderr: " .. (aerr or ""))
      T.writefile(work .. "/failed_seed" .. seed .. "_prog" .. i .. ".lua", src)
    else
      passed = passed + 1
    end
  end
end

print(string.format("fuzz seed=%d: %d passed, %d failed", seed, passed, failed))
if not keep and failed == 0 then T.run("rm -rf " .. T.shquote(work)) end
if failed > 0 then
  print("failing programs kept in " .. work)
  os.exit(1)
end
