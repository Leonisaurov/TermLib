-- Independent LuaMake validation. It checks produced artifacts and
-- behaviour, not only exit codes, and never modifies the product's corpus.
--
-- The Xmake differential only runs when `xmake` is on PATH (the CI deep
-- profile installs it); everything else runs locally.
--
-- usage: lua5.4 quality/luamake/audit.lua [--json=PATH] [--md=PATH] [--keep]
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
opts.json = opts.json or (lab.quality .. "/reports/luamake-audit.json")
opts.md = opts.md or (lab.quality .. "/reports/luamake-audit.md")

local work = lab.workdir("luamake-audit")
lab.scratch = work
local checks = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-36s %s", ok and "PASS" or "FAIL", id, detail or ""))
end
local function skip(id, why)
  checks[#checks + 1] = { id = id, status = "SKIP", detail = why }
  print(string.format("%-4s %-36s %s", "SKIP", id, why))
end

local LUAMAKE = lab.host_lua .. " " .. lab.shquote(lab.product .. "/bin/luamake")
local project = work .. "/project"
lab.mkdirp(project .. "/src")

local function exists(path)
  local f = io.open(path, "r")
  if f then f:close() return true end
  return false
end

local function write_project(version)
  lab.writefile(project .. "/xmake.lua", [[
set_project("quality-probe")
set_version("1.0.0")
target("app")
  set_kind("binary")
  add_files("src/main.c", "src/util.c")
  add_includedirs("src")
  set_outputdir("build/bin")
]])
  lab.writefile(project .. "/src/util.h", "#ifndef UTIL_H\n#define UTIL_H\nint util(void);\n#endif\n")
  lab.writefile(project .. "/src/util.c",
    string.format('#include "util.h"\nint util(void) { return %d; }\n', version))
  lab.writefile(project .. "/src/main.c",
    '#include <stdio.h>\n#include "util.h"\nint main(void) { printf("v=%d\\n", util()); return 0; }\n')
end
write_project(1)

local function lm(args, o)
  o = o or {}
  o.cwd = project
  return lab.exec(LUAMAKE .. " " .. args, o)
end
local function app_run()
  return lab.exec(lab.shquote(project .. "/build/bin/app"), { cwd = project })
end
local function mtime(path)
  local rc, out = lab.exec("stat -c %Y " .. lab.shquote(path), { cwd = project })
  return rc == 0 and out:gsub("%s+$", "") or nil
end

-- 1. Build produces a working artifact.
local rc, out, err = lm("build")
check("build.artifact", rc == 0 and exists(project .. "/build/bin/app"),
  string.format("rc=%d err=%s", rc, err:gsub("%s+", " "):sub(1, 120)))
local arc, aout = app_run()
check("build.runs", arc == 0 and aout == "v=1\n", string.format("rc=%d out=%q", arc, aout))

-- 2. Incrementality is measured by real compiler invocations, not by equal
--    hashes or mtimes: a shim `cc` on PATH logs every call.
local _, cc_path = lab.exec("which cc")
cc_path = cc_path:gsub("%s+$", "")
local shim = work .. "/shim"
lab.mkdirp(shim)
local cc_log = work .. "/cc.log"
lab.writefile(shim .. "/cc", table.concat({
  "#!/bin/sh",
  'printf "%s\\n" "$*" >> "$CC_LOG"',
  "exec " .. cc_path .. ' "$@"',
}, "\n") .. "\n")
lab.exec("chmod +x " .. lab.shquote(shim .. "/cc"))
local function with_cc(args, o)
  o = o or {}
  o.cwd = project
  return lab.exec("env CC=" .. lab.shquote(shim .. "/cc") .. " CC_LOG=" .. lab.shquote(cc_log)
    .. " PATH=" .. lab.shquote(shim) .. ":$PATH " .. LUAMAKE .. " " .. args, o)
end
-- Compile invocations: link lines do not carry -c.
local function compiles()
  local n = 0
  for line in (lab.readfile(cc_log) or ""):gmatch("[^\n]+") do
    if line:find("%-c") then n = n + 1 end
  end
  return n
end
local function reset_log() os.remove(cc_log) end

lm("clean")
reset_log()
with_cc("build")
check("incremental.first", compiles() == 2, "compiler calls=" .. compiles())

local m1 = mtime(project .. "/build/bin/app")
reset_log()
with_cc("build")
local m2 = mtime(project .. "/build/bin/app")
check("incremental.noop", compiles() == 0 and m1 == m2,
  string.format("compiler calls=%d, mtime %s -> %s", compiles(), tostring(m1), tostring(m2)))

-- 3. A source change rebuilds exactly that object and changes behaviour.
write_project(2)
reset_log()
with_cc("build")
local arc2, aout2 = app_run()
check("incremental.source", compiles() == 1 and arc2 == 0 and aout2 == "v=2\n",
  string.format("compiler calls=%d out=%q", compiles(), aout2))

-- 4. A header change invalidates exactly the objects that include it (both
--    translation units include util.h), and reuses the cached object names.
lab.writefile(project .. "/src/util.h", "#ifndef UTIL_H\n#define UTIL_H\nint util(void);\n/* touched */\n#endif\n")
reset_log()
with_cc("build")
local obj_count = 0
local p = io.popen("find " .. lab.shquote(project .. "/build") .. " -name 'src_util_c-*.o' -type f")
for _ in p:lines() do obj_count = obj_count + 1 end
p:close()
check("incremental.header", compiles() == 2 and obj_count == 1,
  string.format("compiler calls=%d util objects=%d", compiles(), obj_count))

-- 5. Parallel build yields the same artifact.
lm("clean")
local rcp = lm("-j 4 build")
local rcp_run, rcp_out = app_run()
check("parallel.j4", rcp == 0 and rcp_out == "v=2\n", string.format("rc=%d out=%q", rcp, rcp_out))

-- 6. Clean removes outputs.
lm("clean")
check("clean", not exists(project .. "/build/bin/app"))

-- 7. Install / uninstall into a prefix.
local prefix = work .. "/prefix"
lm("build")
local rci = lm("install " .. lab.shquote(prefix))
local installed = exists(prefix .. "/bin/app")
local rcu = lm("uninstall " .. lab.shquote(prefix))
local removed = not exists(prefix .. "/bin/app")
check("install.uninstall", rci == 0 and installed and rcu == 0 and removed,
  string.format("install=%d present=%s uninstall=%d removed=%s",
    rci, tostring(installed), rcu, tostring(removed)))

-- 8. A cancelled build leaves no unusable lock or torn cache: the next
--    build must not hang and must produce the right artifact.
lm("--force build", { timeout = 1 })
local rcr, outr = lm("build", { timeout = 120 })
local rcr_run, rcr_out = app_run()
check("cancelled.then.build", rcr == 0 and rcr_out == "v=2\n",
  string.format("rc=%d out=%q", rcr, rcr_out))

-- 9. Reproducibility: two clean builds of the same inputs are byte-identical.
lm("clean")
lm("build")
local _, h1 = lab.exec("sha256sum build/bin/app", { cwd = project })
lm("clean")
lm("build")
local _, h2 = lab.exec("sha256sum build/bin/app", { cwd = project })
check("reproducible.binary", h1 == h2 and h1 ~= "", (h1:sub(1, 16) .. " vs " .. h2:sub(1, 16)))

-- 10. Xmake differential (CI-only: xmake is not installed here).
local has_xmake = lab.exec("which xmake") == 0
if has_xmake then
  -- Outside the TermLib tree: Xmake would otherwise pick up the repository's
  -- own xmake.lua as the project (set_basedir is not an Xmake 3.1.3 interface).
  local xbase = os.getenv("RUNNER_TEMP") or os.getenv("TMPDIR") or "/tmp"
  local ref = xbase .. "/quality-xmake-project"
  lab.mkdirp(ref .. "/src")
  lab.writefile(ref .. "/xmake.lua", [[
set_project("quality-probe")
set_version("1.0.0")
target("app")
  set_kind("binary")
  add_files("src/main.c", "src/util.c")
  add_includedirs("src")
]])
  lab.writefile(ref .. "/src/util.h", "#ifndef UTIL_H\n#define UTIL_H\nint util(void);\n#endif\n")
  lab.writefile(ref .. "/src/util.c", '#include "util.h"\nint util(void) { return 7; }\n')
  lab.writefile(ref .. "/src/main.c", '#include <stdio.h>\n#include "util.h"\nint main(void) { printf("v=%d\\n", util()); return 0; }\n')
  local xrc, xf_out, xf_err = lab.exec("xmake f -y", { cwd = ref, timeout = 300 })
  local xb, xb_out, xb_err = lab.exec("xmake -y", { cwd = ref, timeout = 300 })
  -- The exact Xmake output layout is not a contract: locate the binary.
  local _, found = lab.exec("find build -type f -name app 2>/dev/null | head -1", { cwd = ref })
  found = (found or ""):gsub("%s+$", "")
  local xrun_rc, xrun = nil, ""
  if found ~= "" then xrun_rc, xrun = lab.exec(lab.shquote(found), { cwd = ref }) end
  -- luamake on the same sources
  local lp = work .. "/luamake-project"
  lab.mkdirp(lp .. "/src")
  lab.exec("cp -r " .. lab.shquote(ref .. "/src/.") .. " " .. lab.shquote(lp .. "/src"), { cwd = work })
  lab.writefile(lp .. "/xmake.lua", [[
set_project("quality-probe")
target("app")
  set_kind("binary")
  add_files("src/main.c", "src/util.c")
  add_includedirs("src")
  set_outputdir("build/bin")
]])
  local lrc = lab.exec(LUAMAKE .. " build", { cwd = lp, timeout = 300 })
  local lrun_rc, lrun = lab.exec(lab.shquote(lp .. "/build/bin/app"), { cwd = lp })
  check("xmake.differential",
    xrc == 0 and xb == 0 and lrc == 0 and xrun_rc == 0 and lrun_rc == 0 and xrun == lrun,
    string.format("xmake=%d/%d luamake=%d run=%s/%s xout=%q lout=%q err=%s", xrc, xb, lrc,
      tostring(xrun_rc), tostring(lrun_rc), xrun, lrun,
      (xf_out .. xf_err .. xb_out .. xb_err):gsub("%s+", " "):sub(1, 200)))
else
  skip("xmake.differential", "xmake not installed (CI deep profile installs it)")
end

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
local md = { "# LuaMake independent audit", "",
  string.format("- Pins: product `%s`, LuaNC `%s`; `xmake` on PATH: %s",
    lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7), tostring(has_xmake)),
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
