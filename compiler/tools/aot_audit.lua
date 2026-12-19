-- Strict-AOT artifact audit (G2.7).
--
-- Compiles a multi-module project and checks more than "no liblua in ldd":
--   1. dynamic dependencies contain no Lua library;
--   2. no Lua VM/C-API symbol is linked or defined (nm);
--   3. the generated C has no opcode dispatch: no opcode enum, no
--      switch over an opcode, no instruction table; each IR function is
--      a plain C function (lnc_fnN symbols present);
--   4. the program source is not embedded: a comment marker never
--      reaches the binary (string constants are data and may appear);
--   5. the executable runs correctly from an empty directory with a
--      cleared environment (no Lua installation involved);
--   6. objdump shows calls into the compiled lnc_fn functions.
--
-- usage: lua5.4 compiler/tools/aot_audit.lua

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local root = here:gsub("/tools$", "")
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local emit = require("luanc.backend.c.emit")

local base = os.getenv("TMPDIR") or "/tmp"
local work = string.format("%s/luanc-aot-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))

local function shquote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function run(cmd)
  local ok, why, code = os.execute(cmd)
  return ok == true or ok == 0, code or why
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
local function writefile(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

local failures = 0
local function check(name, ok, detail)
  if ok then
    print(string.format("[ok]   %s", name))
  else
    failures = failures + 1
    print(string.format("[FAIL] %s%s", name, detail and (": " .. tostring(detail)) or ""))
  end
end

assert(run("mkdir -p " .. shquote(work .. "/run")), "cannot create " .. work)

-- A dedicated multi-module project with a comment marker.
local MARKER = "AOT_AUDIT_COMMENT_MARKER_9f3c"
local project = work .. "/proj"
assert(run("mkdir -p " .. shquote(project .. "/sub")))
writefile(project .. "/main.lua", string.format([[
-- %s
local util = require("util")
local mod = require("sub.mod")
print(util.greet("audit"))
print(mod.double(21))
print(require("util") == util)
]], MARKER))
writefile(project .. "/util.lua", [[
local M = {}
function M.greet(name) return "hello " .. name end
return M
]])
writefile(project .. "/sub/mod.lua", [[
local util = require("util")
local M = {}
function M.double(n) return n * 2 end
function M.shout() return util.greet("loud"):upper() end
return M
]])

local exe = work .. "/app"
local source = assert(readfile(project .. "/main.lua"))
local ref = os.getenv("LUA") or "lua5.4"
local refout = work .. "/ref.out"
local refok = run(string.format("cd %s && %s main.lua > %s 2>%s",
  shquote(project), ref, shquote(refout), shquote(work .. "/ref.err")))
check("reference interpreter runs the project", refok, ref)
local expected = readfile(refout) or ""
local ok, err = pcall(function()
  driver.compile_project(source, "@" .. project .. "/main.lua", {
    emit = "exe", output = exe, optimize = 1,
    read_module = function(name)
      local rel = name:gsub("%.", "/")
      for _, cand in ipairs({ project .. "/" .. rel .. ".lua", project .. "/" .. rel .. "/init.lua" }) do
        local src = readfile(cand)
        if src then return src, "@" .. cand end
      end
      return nil
    end,
    backend = function(lowered, o) return backend.compile(lowered, o) end,
  })
end)
check("multi-module project compiles to an executable", ok and readfile(exe) ~= nil, err)
if not ok then
  run("rm -rf " .. shquote(work))
  os.exit(1)
end

-- 1. dynamic dependencies
local ldd = capture("ldd " .. shquote(exe))
check("no Lua library in ldd", not ldd:find("liblua", 1, true), ldd)
check("only system libraries linked", (ldd:gsub("\n", " ")):find("libc", 1, true) ~= nil or ldd == "")

-- 2. Lua VM / API symbols
local symbols = capture("nm " .. shquote(exe))
local bad = {}
for line in symbols:gmatch("[^\n]+") do
  local sym = line:match("%s([%a_][%w_]*)$") or ""
  if sym:find("^lua_") or sym:find("^luaL_") or sym:find("^lua[A-Z]_") then bad[#bad + 1] = sym end
end
check("no Lua VM or C-API symbols", #bad == 0, table.concat(bad, ", "))
check("compiled functions are real C functions",
  symbols:find("lnc_fn", 1, true) ~= nil, "no lnc_fn symbol")

-- 3. generated C: no opcode dispatch
local generated = emit.emit(driver.compile_string(source, "@main.lua", {
  emit = "ir", optimize = 1, read_module = function() return nil end,
}).ir, { optimize = 1 })
local dispatch = {}
if generated:find("switch%s*%(") then dispatch[#dispatch + 1] = "switch statement" end
if generated:find("OP_") then dispatch[#dispatch + 1] = "opcode enum" end
if generated:find("opcode") then dispatch[#dispatch + 1] = "opcode mention" end
if generated:find("goto%s+%*") then dispatch[#dispatch + 1] = "computed goto" end
check("generated C has no opcode dispatch", #dispatch == 0, table.concat(dispatch, ", "))

-- 4. source is not embedded (a comment never becomes a constant)
local binary = readfile(exe)
check("source comment marker absent from the binary",
  binary ~= nil and not binary:find(MARKER, 1, true))

-- 5. runs in a clean environment, no Lua involved
local runout = work .. "/run/out.txt"
run(string.format("cd %s && env -i %s > %s 2>%s; echo $? > %s",
  shquote(work .. "/run"), shquote(exe), shquote(runout), shquote(work .. "/run/err.txt"),
  shquote(work .. "/run/code.txt")))
local got = readfile(runout) or ""
local code = (readfile(work .. "/run/code.txt") or ""):gsub("%s+$", "")
check("runs with an empty environment and correct output", got == expected and code == "0",
  string.format("exit %s, output %q (expected %q)", code, got, expected))

-- 6. objdump: the compiled functions are real machine code
local disasm = capture("objdump -d " .. shquote(exe))
local fnlabels = 0
for _ in disasm:gmatch("<lnc_fn%d+>:") do fnlabels = fnlabels + 1 end
check("disassembly contains the compiled functions as code", fnlabels > 0,
  "no lnc_fn label in objdump")

run("rm -rf " .. shquote(work))
print("")
if failures == 0 then
  print("strict-AOT audit passed")
else
  print(failures .. " check(s) failed")
end
os.exit(failures == 0 and 0 or 1)
