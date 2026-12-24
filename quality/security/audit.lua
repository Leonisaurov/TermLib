-- Security and robustness probes for the pinned trees. Every probe is
-- black-box: it drives the documented CLI or the public library API and
-- checks an observable property, never an internal variable.
--
-- usage: lua5.4 quality/security/audit.lua [--json=PATH] [--md=PATH] [--keep]
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path

local lab = require("lab")
local json = require("json")

local opts = { keep = false }
for _, a in ipairs(arg or {}) do
  if a == "--keep" then opts.keep = true
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6) end
end
opts.json = opts.json or (lab.quality .. "/reports/security-audit.json")
opts.md = opts.md or (lab.quality .. "/reports/security-audit.md")

local work = lab.workdir("security")
lab.scratch = work
lab.mkdirp(work .. "/build")

local checks = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-40s %s", ok and "PASS" or "FAIL", id, detail or ""))
end
local function skip(id, why)
  checks[#checks + 1] = { id = id, status = "SKIP", detail = why }
  print(string.format("%-4s %-40s %s", "SKIP", id, why))
end
local function sh(cmd, o)
  o = o or {}
  o.cwd = o.cwd or work
  return lab.exec(cmd, o)
end

-- A. Serialized data is data: a cache file must never reach a library.
package.path = lab.product .. "/luamake/?.lua;" .. package.path
local evaluator = require("evaluator")
local marker = work .. "/executed.marker"

local hostile = {
  ["direct call"] = string.format('return os.execute("touch %s")', marker),
  ["deferred call"] = string.format('return { run = function() os.execute("touch %s") end }', marker),
  ["require"] = 'return require("os")',
  ["setmetatable"] = 'return setmetatable({}, {})',
  ["debug"] = 'return debug and debug.getinfo',
}
for name, payload in pairs(hostile) do
  local data = evaluator.load_data(payload, "=hostile")
  local executed = false
  if type(data) == "table" and type(data.run) == "function" then
    local ok = pcall(data.run)
    executed = ok
  elseif type(data) == "table" and data.execute then executed = true end
  local exists = io.open(marker, "r") ~= nil
  if exists then os.remove(marker) end
  -- A plain table literal is data and may be returned; what must never
  -- happen is that the payload executes or reaches a library.
  check("data.cannot.execute." .. name:gsub("%s", "_"),
    not executed and not exists,
    string.format("load_data=%s executed=%s marker=%s", type(data), tostring(executed), tostring(exists)))
end
do
  local data = evaluator.load_data('return { 1, 2, x = "y" }', "=ok")
  check("data.plain.table.accepted", type(data) == "table" and data[2] == 2 and data.x == "y")
  local bad = evaluator.load_data('local x = 1', "=no-return")
  check("data.must.return.table", bad == nil)
end

-- B. Script sandbox is namespacing, as documented: the script sees only the
--    environment it is given (not the caller's globals).
local script = work .. "/script.lua"
lab.writefile(script, 'seen = (os ~= nil); x = (x or 0) + 1\nreturn x\n')
local env = { x = 41 }
local chunk = evaluator.load_script(script, env)
local ok, value = pcall(chunk)
check("script.sandbox.env", ok and value == 42 and env.x == 42 and env.seen == false,
  string.format("ok=%s value=%s seen=%s", tostring(ok), tostring(value), tostring(env.seen)))

-- Dynamic program used by the cache probes.
local dyn_prog = work .. "/dyn.lua"
lab.writefile(dyn_prog, [[
local s = "return " .. "40 + 2"
local f, err = load(s)
if f then print("loaded", f()) else print("refused", type(err), err and (err:lower():find("permission") ~= nil) or false) end
]])
local dyn_exe = lab.compile(dyn_prog, { level = 1, mode = "dynamic", outdir = work .. "/build" })
if not dyn_exe then
  check("dynamic.build", false, "could not build the dynamic probe")
else
  local runtime = lab.luanc .. "/compiler/src/luanc/backend/c/runtime"
  local function dyn_env(cache, extra)
    return table.concat({
      "LUANC_BIN=" .. lab.shquote(lab.host_lua .. " " .. lab.luanc .. "/compiler/tools/luanc.lua"),
      "CC=cc", "LUANC_RUNTIME_DIR=" .. lab.shquote(runtime),
      "LUANC_DYNCACHE=" .. lab.shquote(cache),
      extra or "",
    }, " ")
  end

  -- C. A fresh cache is created private to the user.
  local fresh = work .. "/fresh-cache"
  local rc, out = lab.run_exe(dyn_exe, { env = dyn_env(fresh), timeout = 120 })
  local _, mode = sh("stat -c %a " .. lab.shquote(fresh))
  check("dyncache.created.private", rc == 0 and out:find("loaded") ~= nil and mode:gsub("%s+$", "") == "700",
    string.format("rc=%d mode=%q out=%q", rc, mode:gsub("%s+$", ""), out:gsub("%s+$", "")))

  -- D. A world-writable cache is refused.
  local open_cache = work .. "/open-cache"
  lab.mkdirp(open_cache)
  sh("chmod 777 " .. lab.shquote(open_cache))
  local rc2, out2 = lab.run_exe(dyn_exe, { env = dyn_env(open_cache), timeout = 120 })
  check("dyncache.world.writable.refused", out2:find("loaded") == nil,
    string.format("rc=%d out=%q", rc2, out2:gsub("%s+$", ""):sub(1, 120)))

  -- E. A symlink must not launder a world-writable cache.
  local link = work .. "/link-cache"
  sh("ln -s " .. lab.shquote(open_cache) .. " " .. lab.shquote(link))
  local rc3, out3 = lab.run_exe(dyn_exe, { env = dyn_env(link), timeout = 120 })
  check("dyncache.symlink.not.laundered", out3:find("loaded") == nil,
    string.format("rc=%d out=%q", rc3, out3:gsub("%s+$", ""):sub(1, 120)))

  -- F. A corrupted cached module is rejected and rebuilt.
  local warm = work .. "/warm-cache"
  lab.run_exe(dyn_exe, { env = dyn_env(warm), timeout = 120 })
  local corrupted = 0
  local p = io.popen("find " .. lab.shquote(warm) .. " -type f")
  for file in p:lines() do
    local data = lab.readfile(file)
    if data and #data > 0 then
      local byte = data:byte(math.floor(#data / 2))
      local pos = math.floor(#data / 2)
      lab.writefile(file, data:sub(1, pos - 1) .. string.char((byte + 1) % 256) .. data:sub(pos + 1))
      corrupted = corrupted + 1
    end
  end
  p:close()
  local rc4, out4 = lab.run_exe(dyn_exe, { env = dyn_env(warm), timeout = 120 })
  check("dyncache.corrupt.rejected", corrupted > 0 and rc4 == 0 and out4:find("loaded") ~= nil,
    string.format("corrupted=%d rc=%d out=%q", corrupted, rc4, out4:gsub("%s+$", "")))

  -- G. Paths with spaces and quotes.
  local weird = work .. "/weird cache 'q'"
  local rc5, out5 = lab.run_exe(dyn_exe, { env = dyn_env(weird), timeout = 120 })
  check("dyncache.weird.path", rc5 == 0 and out5:find("loaded") ~= nil,
    string.format("rc=%d out=%q", rc5, out5:gsub("%s+$", "")))

  -- H. Four concurrent writers on one cold cache.
  local shared = work .. "/shared-cache"
  local conc_script = work .. "/conc.sh"
  lab.writefile(conc_script, table.concat({
    "for i in 1 2 3 4; do",
    dyn_env(shared) .. " " .. lab.shquote(dyn_exe) .. " > " .. lab.shquote(work) .. "/conc-$i.out 2>&1 &",
    "done",
    "wait",
  }, "\n") .. "\n")
  sh("sh " .. lab.shquote(conc_script), { timeout = 240 })
  local good = 0
  for i = 1, 4 do
    local o = lab.readfile(string.format("%s/conc-%d.out", work, i)) or ""
    if o:find("loaded") then good = good + 1 end
  end
  check("dyncache.concurrent.cold", good == 4, good .. "/4 loaded")
end

-- I. Secrets are never echoed by the CLI.
local secret = "QUALITY_SUPERSECRET_123"
local rc6, out6, err6 = sh(table.concat({ lab.host_lua, lab.shquote(lab.product .. "/bin/luamake"),
  "--remote-cache-secret=" .. secret, "--verbose", "list" }, " "), { timeout = 120 })
check("cli.secret.not.echoed",
  (out6 .. err6):find(secret, 1, true) == nil,
  string.format("rc=%d leaked=%s", rc6, tostring((out6 .. err6):find(secret, 1, true) ~= nil)))

-- Report.
local summary = { total = #checks, pass = 0, fail = 0, skip = 0 }
for _, c in ipairs(checks) do
  if c.status == "SKIP" then summary.skip = summary.skip + 1
  elseif c.ok then summary.pass = summary.pass + 1
  else summary.fail = summary.fail + 1 end
end
lab.writefile(opts.json, json.encode({
  pin = lab.pins(),
  summary = summary, checks = checks,
}) .. "\n")
local md = { "# Security and robustness audit", "",
  string.format("- Pins: product `%s`, LuaNC `%s`", lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7)),
  string.format("- Result: **%d checks, %d pass, %d fail, %d skip**", summary.total, summary.pass, summary.fail, summary.skip),
  "", "| Status | Check | Detail |", "| --- | --- | --- |" }
for _, c in ipairs(checks) do
  md[#md + 1] = string.format("| %s | `%s` | %s |", c.status or (c.ok and "PASS" or "FAIL"), c.id,
    (c.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 220))
end
lab.writefile(opts.md, table.concat(md, "\n") .. "\n")
print(string.format("\n%d checks, %d pass, %d fail, %d skip", summary.total, summary.pass, summary.fail, summary.skip))
if opts.keep then print("work directory kept: " .. work) else os.execute("rm -rf " .. lab.shquote(work)) end
os.exit(summary.fail == 0 and 0 or 1)
