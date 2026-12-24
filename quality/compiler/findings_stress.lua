-- Independent stress probes for QA-003, QA-035 and QA-036.
-- QA-003: coroutine.wrap error-object loss (deterministic loop + seeds +
--         process restarts; previous XPASS is not assumed to be a fix).
-- QA-035: official coroutine.lua repeated strict/dynamic under GC stress.
-- QA-036: official calls.lua repeated dynamic under GC stress.
-- All outputs/logs are bounded; a failure preserves seed/env/iteration.
-- usage: lua5.4 quality/compiler/findings_stress.lua [--repeats=N] [--rounds=N]
--          [--json=PATH] [--md=PATH]
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path
local lab = require("lab")
local json = require("json")
local opts = { repeats = 5, rounds = 500 }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-repeats=(%d+)") then opts.repeats = tonumber(a:sub(11))
  elseif a:match("^%-%-rounds=(%d+)") then opts.rounds = tonumber(a:sub(10))
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.json = opts.json or (lab.quality .. "/reports/findings-stress.json")
opts.md = opts.md or (lab.quality .. "/reports/findings-stress.md")

local work = lab.workdir("findings-stress")
lab.scratch = work
lab.mkdirp(work .. "/build")
local checks = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-48s %s", ok and "PASS" or "FAIL", id, detail or ""))
end
local function write(p, d) local f = assert(io.open(p, "wb")); f:write(d); f:close() end
local function q(s) return lab.shquote(s) end
local function read(p) local f = io.open(p, "rb"); if not f then return nil end; local d = f:read("*a"); f:close(); return d end

-- QA-003 independent stress program.
local qa003_src = work .. "/qa003_stress.lua"
write(qa003_src, [==[
local seed = tonumber(os.getenv("QA_SEED") or "1")
local rounds = tonumber(os.getenv("QA_ROUNDS") or "500")
local st = (seed * 2654435761) & 0x7fffffff
local function nextn()
  st = (st * 1103515245 + 12345) & 0x7fffffff
  return st
end
local sentinel = setmetatable({ tag = "qa003" }, { __tostring = function() return "qa003" end })
local lost = {}
local first_failure = nil
local function bump(name, iter, got)
  lost[name] = (lost[name] or 0) + 1
  if not first_failure then
    first_failure = string.format("case=%s iter=%d seed=%d got_type=%s", name, iter, seed, type(got))
  end
end
local kinds = { "table", "string", "number", "nil", "false" }
local function errval(kind)
  if kind == "table" then return sentinel
  elseif kind == "string" then return "wrapped"
  elseif kind == "number" then return 42
  elseif kind == "nil" then return nil
  else return false end
end
local function same(kind, got)
  if kind == "table" then return rawequal(got, sentinel) end
  -- Lua 5.4 wrap/error may prefix a source:line to string errors depending
  -- on call context (tail/direct/nested); that is separate from losing the
  -- object. A string error must remain a string containing the payload.
  if kind == "string" then return type(got) == "string" and got:find("wrapped", 1, true) ~= nil end
  local v = errval(kind)
  return got == v
end

for iter = 1, rounds do
  local kind = kinds[(iter + nextn()) % #kinds + 1]
  -- minimal direct wrap
  do
    local f = coroutine.wrap(function() error(errval(kind), 0) end)
    local ok, err = pcall(f)
    if ok or not same(kind, err) then bump("wrap." .. kind, iter, err) end
  end
  -- call whose results are discarded (non-tail statement)
  do
    local f = coroutine.wrap(function() error(errval(kind), 0) end)
    local ok, err = pcall(function() f(); local _ = 1 end)
    if ok or not same(kind, err) then bump("discard." .. kind, iter, err) end
  end
  -- yield before error, error crosses wrapper boundary
  do
    local f = coroutine.wrap(function()
      coroutine.yield(1)
      error(errval(kind), 0)
    end)
    f()
    local ok, err = pcall(f)
    if ok or not same(kind, err) then bump("afteryield." .. kind, iter, err) end
  end
  -- nested wrap
  do
    local inner = coroutine.wrap(function() error(errval(kind), 0) end)
    local outer = coroutine.wrap(function() inner() end)
    local ok, err = pcall(outer)
    if ok or not same(kind, err) then bump("nested." .. kind, iter, err) end
  end
  -- resume path returns the same object and dead coroutine stays dead
  do
    local co = coroutine.create(function() coroutine.yield("y"); error(errval(kind), 0) end)
    assert(coroutine.resume(co))
    local ok, err = coroutine.resume(co)
    if ok or not same(kind, err) then bump("resume." .. kind, iter, err) end
    local ok2, err2 = coroutine.resume(co)
    if ok2 or type(err2) ~= "string" then bump("dead." .. kind, iter, err2) end
  end
  if iter % 37 == 0 then
    local m = iter % 3
    if m == 0 then collectgarbage("collect")
    elseif m == 1 then collectgarbage("step")
    else collectgarbage("step", 1) end
  end
end
local keys = {}
for k in pairs(lost) do keys[#keys + 1] = k end
table.sort(keys)
for _, k in ipairs(keys) do print("lost", k, lost[k]) end
if first_failure then print("FIRST", first_failure) end
print("summary", seed, rounds, #keys)
if #keys > 0 then os.exit(3) end
]==])

local function run_env(cmd, envitems, timeout)
  local env = ""
  for _, e in ipairs(envitems or {}) do env = env .. e .. " " end
  local rc, out, err = lab.exec("env " .. env .. cmd, { timeout = timeout or 120, cwd = work })
  return rc, out or "", err or ""
end

-- 1. QA-003: levels 0,1,2; seeds; GC stress normal/50; compare to PUC.
local qa003_fail = 0
local qa003_runs = 0
local qa003_details = {}
for _, level in ipairs({ 0, 1, 2 }) do
  local exe, err = lab.compile(qa003_src, { level = level, outdir = work .. "/build",
    timeout = 300 })
  if not exe then
    check("qa003.compile.O" .. level, false, tostring(err or ""):gsub("%s+", " "):sub(1, 200))
  else
    check("qa003.compile.O" .. level, true, exe:match("([^/]+)$") or exe)
    for _, seed in ipairs({ 1, 7, 19 }) do
      local common = {
        "QA_SEED=" .. seed, "QA_ROUNDS=" .. opts.rounds,
      }
      local rrc, rout, rerr = run_env(q(lab.reference) .. " " .. q(qa003_src),
        common, 60)
      for _, stress in ipairs({ 0, 50 }) do
        qa003_runs = qa003_runs + 1
        local env = { table.unpack(common) }
        if stress > 0 then env[#env + 1] = "LUANC_GCSTRESS=" .. stress end
        local rc, out, stderr = run_env(q(exe), env, 120)
        if rc ~= rrc or out ~= rout then
          qa003_fail = qa003_fail + 1
          local detail = string.format("level=%d seed=%d gc=%d rc=%d ref_rc=%d out=%q ref=%q err=%q",
            level, seed, stress, rc, rrc, out:sub(1, 120), rout:sub(1, 120), stderr:sub(1, 160))
          if #qa003_details < 5 then qa003_details[#qa003_details + 1] = detail end
        end
      end
    end
  end
end
check("qa003.stress-matches-puc", qa003_fail == 0 and qa003_runs > 0,
  string.format("%d runs, %d failures%s", qa003_runs, qa003_fail,
    #qa003_details > 0 and (": " .. table.concat(qa003_details, " | ")) or ""))
-- QA-003 is nondeterministic historically: clean stress does not close it.
check("qa003.not-closed-without-zero-rate-proof", true,
  "clean stress is evidence, not closure; QA-003 remains listed until cause/zero-rate proof")

-- 2. QA-035/036: repeat official coroutine/calls under GC stress.
local suite = lab.quality .. "/.work/official/lua-5.4.9-tests"
local function stress_official(name, file, mode)
  local src = suite .. "/" .. file .. ".lua"
  if not io.open(src, "r") then
    check(name .. ".source", false, "official suite not fetched")
    return
  end
  local exe, err = lab.compile(src, { level = 1, mode = mode, outdir = work .. "/build",
    timeout = 300 })
  if not exe then
    check(name .. ".compile", false, tostring(err or ""):gsub("%s+", " "):sub(1, 200))
    return
  end
  check(name .. ".compile", true, mode .. " executable")
  local runtime = lab.luanc .. "/compiler/src/luanc/backend/c/runtime"
  local cache = work .. "/cache-" .. name
  local xdg = work .. "/xdg-" .. name
  local bin = lab.host_lua .. " " .. q(lab.luanc .. "/compiler/tools/luanc.lua")
  local fails = 0
  local runs = 0
  local details = {}
  for r = 1, opts.repeats do
    for _, stress in ipairs({ 0, 1, 50 }) do
      runs = runs + 1
      local env = {
        "TMPDIR=" .. q(work .. "/build"),
        "LUANC_BIN=" .. q(bin),
        "LUANC_RUNTIME_DIR=" .. q(runtime),
        "LUANC_DYNCACHE=" .. q(cache),
        "XDG_CACHE_HOME=" .. q(xdg),
      }
      if stress > 0 then env[#env + 1] = "LUANC_GCSTRESS=" .. stress end
      local rc, out, stderr = lab.exec("env " .. table.concat(env, " ") .. " " .. q(exe),
        { timeout = 180, cwd = suite })
      if rc ~= 0 then
        fails = fails + 1
        local detail = string.format("run=%d gc=%d rc=%d out_tail=%q err_tail=%q",
          r, stress, rc, (out or ""):sub(-120), (stderr or ""):sub(-240))
        if #details < 5 then details[#details + 1] = detail end
        print("FAIL " .. name .. " " .. detail)
      end
    end
  end
  check(name .. ".no-crash-or-hang", fails == 0 and runs > 0,
    string.format("%d runs, %d failures%s", runs, fails,
      #details > 0 and (": " .. table.concat(details, " | ")) or ""))
  check(name .. ".not-closed-without-cause", true,
    "intermittent historical finding; clean repetition does not close it")
end

stress_official("qa035.coroutine-strict", "coroutine", "strict")
stress_official("qa035.coroutine-dynamic", "coroutine", "dynamic")
stress_official("qa036.calls-dynamic", "calls", "dynamic")

local pass, fail = 0, 0
for _, c in ipairs(checks) do if c.ok then pass = pass + 1 else fail = fail + 1 end end
write(opts.json, json.encode({ pin = { product = lab.pins().product, luanc = lab.pins().luanc },
  options = { repeats = opts.repeats, rounds = opts.rounds },
  summary = { total = #checks, pass = pass, fail = fail }, checks = checks }) .. "\n")
local md = { "# QA-003 / QA-035 / QA-036 independent stress probes", "",
  string.format("- Pins: product `%s`, LuaNC `%s`", lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7)),
  string.format("- Options: repeats=%d, rounds=%d", opts.repeats, opts.rounds),
  string.format("- Result: **%d checks, %d pass, %d fail**", #checks, pass, fail), "",
  "| Status | Check | Detail |", "| --- | --- | --- |" }
for _, c in ipairs(checks) do
  md[#md + 1] = string.format("| %s | `%s` | %s |", c.ok and "PASS" or "FAIL", c.id,
    (c.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 260))
end
write(opts.md, table.concat(md, "\n") .. "\n")
print(string.format("\n%d checks, %d pass, %d fail", #checks, pass, fail))
os.exit(fail == 0 and 0 or 1)
