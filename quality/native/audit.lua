-- Independent audit of the native artifacts: is the strict mode real AOT
-- (no hidden interpreter, no bytecode VM, no embedded source), does it
-- self-contain, and is Native Dynamic clearly different?
--
-- usage: lua5.4 quality/native/audit.lua [--json=PATH] [--md=PATH] [--keep]
-- Needs: file, ldd, nm, strings, readelf, strace (optional), gcc, clang.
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
opts.json = opts.json or (lab.quality .. "/reports/native-audit.json")
opts.md = opts.md or (lab.quality .. "/reports/native-audit.md")

local work = lab.workdir("native-audit")
lab.scratch = work
lab.mkdirp(work .. "/build")

local checks = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-34s %s", ok and "PASS" or "FAIL", id, detail or ""))
end
local function skip(id, why)
  checks[#checks + 1] = { id = id, status = "SKIP", detail = why }
  print(string.format("%-4s %-34s %s", "SKIP", id, why))
end
local function sh(cmd, o)
  o = o or {}
  o.cwd = o.cwd or work
  return lab.exec(cmd, o)
end
local function tool(name)
  -- `command` is a shell builtin and cannot be exec'd through the timeout
  -- wrapper; `which` is a real program on this host.
  return sh("which " .. name) == 0
end
local function lines(text)
  local t = {}
  for line in (text or ""):gmatch("[^\n]+") do t[#t + 1] = line end
  return t
end

-- Program under audit (code text distinct from its string literals).
local source = [[
local total = 0
for i = 1, 3 do
  total = total + i
end
local function greet(name)
  return "hello, " .. name
end
print("sum=" .. total, greet("quality"))
]]
local prog = work .. "/prog.lua"
lab.writefile(prog, source)
local ref_rc, ref_out = lab.reference_run(prog)

-- 1. Strict build and execution.
local exe, err = lab.compile(prog, { level = 1, outdir = work .. "/build" })
if not exe then
  check("strict.compile", false, err)
  os.exit(1)
end
check("strict.compile", true, exe)
local rc, out = lab.run_exe(exe)
check("strict.output", rc == ref_rc and out == ref_out, string.format("rc=%d out=%q", rc, out))

-- 2. Self-contained: empty environment and an empty directory.
local rc2, out2 = sh("env -i " .. lab.shquote(exe), { cwd = work })
check("strict.empty.env", rc2 == 0 and out2 == ref_out, string.format("rc=%d out=%q", rc2, out2))

-- 3. Dependencies: no Lua library, libc present.
local _, ldd = sh("ldd " .. lab.shquote(exe))
local has_lua_dep, has_libc = false, false
for _, line in ipairs(lines(ldd)) do
  if line:lower():find("lua", 1, true) then has_lua_dep = true end
  if line:find("libc%.so") then has_libc = true end
end
check("deps.no.liblua", not has_lua_dep, (ldd:gsub("%s+", " "):sub(1, 160)))
check("deps.libc", has_libc)

-- 4. Symbols: no PUC Lua VM/API symbol.
local _, nmd = sh("nm -D " .. lab.shquote(exe) .. " 2>/dev/null")
local _, nmall = sh("nm " .. lab.shquote(exe) .. " 2>/dev/null")
local suspicious = {}
for _, line in ipairs(lines(nmd .. "\n" .. nmall)) do
  local name = line:match("%s([%w_]+)$")
  if name and (name:match("^lua") or name:match("^luaL_")
      or name:find("luaV_execute", 1, true) or name:find("luaD_call", 1, true)
      or name:find("lua_pcall", 1, true)) then
    suspicious[#suspicious + 1] = name
  end
end
table.sort(suspicious)
check("symbols.no.lua.vm", #suspicious == 0, table.concat(suspicious, ","))

-- 5. No bytecode chunk, no embedded source.
local bytes = lab.readfile(exe) or ""
check("artifact.no.bytecode", not bytes:find("\27Lua", 1, true), "no \\27Lua signature")
local code_marker = "for i = 1, 3 do"
check("artifact.no.source", not bytes:find(code_marker, 1, true), "code text not embedded")

-- 6. Emitted C is direct code: runtime calls and generated C functions,
--    no PUC VM dispatch.
local cfile = work .. "/prog.c"
local rc3, c_out, c_err = sh(table.concat({ lab.host_lua, lab.shquote(lab.luanc .. "/compiler/tools/luanc.lua"),
  "compile", lab.shquote(prog), "--emit=c", "-o", lab.shquote(cfile) }, " "), { timeout = 120 })
local code = lab.readfile(cfile) or ""
local has_vm = code:find("luaV_execute", 1, true) or code:find("OP_MOVE", 1, true)
  or code:find("luaD_call", 1, true) or code:find("lua_pcall", 1, true)
check("emit.c.direct", rc3 == 0 and not has_vm and code:find("lnc_", 1, true) ~= nil,
  string.format("rc=%d bytes=%d direct=%s out=%q err=%q", rc3, #code, tostring(not has_vm),
    (c_out or ""):sub(1, 80), (c_err or ""):sub(1, 160)))

-- 7. No hidden interpreter: execve trace has no child process.
if tool("strace") then
  local trace = work .. "/trace.txt"
  sh(string.format("strace -f -e trace=execve -o %s %s", lab.shquote(trace), lab.shquote(exe)))
  local execs = 0
  for _, line in ipairs(lines(lab.readfile(trace) or "")) do
    if line:find("execve(", 1, true) then execs = execs + 1 end
  end
  check("runtime.no.child.exec", execs <= 1, "execve count=" .. execs)
else
  skip("runtime.no.child.exec", "strace not installed")
end

-- 8. gcc and clang produce equivalent programs.
local outputs = {}
for _, cc in ipairs({ "gcc", "clang" }) do
  if tool(cc) then
    local e = lab.compile(prog, { level = 1, outdir = work .. "/build-" .. cc, env = "CC=" .. cc })
    if e then
      local r, o = lab.run_exe(e)
      outputs[cc] = { ok = (r == ref_rc and o == ref_out), out = o }
    else
      outputs[cc] = { ok = false, out = "compile failed" }
    end
  else
    outputs[cc] = { ok = false, out = "missing" }
  end
end
check("cc.gcc", outputs.gcc.ok, outputs.gcc.out:sub(1, 80))
check("cc.clang", outputs.clang.ok, outputs.clang.out:sub(1, 80))

-- 9. Strict vs Native Dynamic are clearly different artifacts.
local dyn_prog = work .. "/dyn.lua"
lab.writefile(dyn_prog, [[
local s = "return " .. "40 + 2"
local f = load(s)
if f then print("loaded", f()) else print("strict-nil") end
]])
local strict_exe = lab.compile(dyn_prog, { level = 1, outdir = work .. "/build-strict" })
local src, sout = lab.run_exe(strict_exe)
check("strict.dynamic.load", src == 0 and sout:find("strict%-nil") ~= nil,
  string.format("rc=%d out=%q", src, sout))

local dyn_exe = lab.compile(dyn_prog, { level = 1, mode = "dynamic", outdir = work .. "/build-dyn" })
if dyn_exe then
  local runtime = lab.luanc .. "/compiler/src/luanc/backend/c/runtime"
  local dyncache = work .. "/dyncache"
  lab.mkdirp(dyncache)
  local env = table.concat({
    "LUANC_BIN=" .. lab.shquote(lab.host_lua .. " " .. lab.luanc .. "/compiler/tools/luanc.lua"),
    "CC=cc", "LUANC_RUNTIME_DIR=" .. lab.shquote(runtime),
    "LUANC_DYNCACHE=" .. lab.shquote(dyncache),
  }, " ")
  local d_rc, d_out, d_err = lab.run_exe(dyn_exe, { env = env, timeout = 120 })
  check("dynamic.load", d_rc == 0 and d_out:find("loaded") ~= nil and d_out:find("42") ~= nil,
    string.format("rc=%d out=%q err=%q", d_rc, d_out:gsub("%s+$", ""), d_err:sub(1, 120)))
  local n_rc, n_out, n_err = lab.run_exe(dyn_exe, { env = "env -u LUANC_BIN", timeout = 60 })
  check("dynamic.needs.compiler", n_rc ~= 0 or n_out:find("strict%-nil") ~= nil or n_out == "",
    string.format("rc=%d out=%q err=%q", n_rc, n_out:gsub("%s+$", ""):sub(1, 80), n_err:sub(1, 120)))
  local _, dnm = sh("nm -D " .. lab.shquote(dyn_exe) .. " 2>/dev/null")
  local _, snm = sh("nm -D " .. lab.shquote(exe) .. " 2>/dev/null")
  check("dynamic.has.dlopen", dnm:find("dlopen", 1, true) ~= nil, "dlopen referenced")
  check("strict.no.dlopen", snm:find("dlopen", 1, true) == nil, "dlopen not referenced")
else
  check("dynamic.compile", false, "dynamic build failed")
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
local md = { "# Native artifact audit", "",
  string.format("- Pins: product `%s`, LuaNC `%s`; gcc/clang as available on the host",
    lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7)),
  string.format("- Result: **%d checks, %d pass, %d fail, %d skip**", summary.total, summary.pass, summary.fail, summary.skip),
  "", "| Status | Check | Detail |", "| --- | --- | --- |" }
for _, c in ipairs(checks) do
  md[#md + 1] = string.format("| %s | `%s` | %s |", c.status or (c.ok and "PASS" or "FAIL"), c.id,
    (c.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 200))
end
lab.writefile(opts.md, table.concat(md, "\n") .. "\n")
print(string.format("\n%d checks, %d pass, %d fail, %d skip", summary.total, summary.pass, summary.fail, summary.skip))
if opts.keep then print("work directory kept: " .. work) else os.execute("rm -rf " .. lab.shquote(work)) end
os.exit(summary.fail == 0 and 0 or 1)
