-- AOT registry shared by several independent runtime states.
--
-- The machine code is one; the constant pools are per state (a string
-- belongs to one state's heap).  This runner compiles a two-module program
-- into separate units and drives it from a C harness that:
--   * creates two states and runs the program on both,
--   * closes the first state and runs the program again on the second,
--   * repeats the whole cycle to check repeated state creation,
-- and runs it under ASan/UBSan with GC stress, where a pool shared between
-- states would be a use-after-free.
--
-- usage: lua5.4 compiler/tests/run_multistate.lua [--keep]

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/?.lua;" .. here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local emit = require("luanc.backend.c.emit")
local T = require("support")

local srcdir = here .. "/../src"
local runtime = srcdir .. "/luanc/backend/c/runtime"
local cc = os.getenv("CC") or "cc"
local keep = false
for _, a in ipairs(arg or {}) do if a == "--keep" then keep = true end end

local function read_module(name)
  local rel = name:gsub("%.", "/")
  for _, cand in ipairs({ here .. "/multistate/" .. rel .. ".lua", srcdir .. "/" .. rel .. ".lua", srcdir .. "/" .. rel .. "/init.lua" }) do
    local src = T.readfile(cand)
    if src then return src, "@" .. cand end
  end
  return nil
end

local base = os.getenv("TMPDIR") or "/tmp"
local workdir = string.format("%s/luanc-multistate-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
assert(T.run("mkdir -p " .. T.shquote(workdir)), "cannot create " .. workdir)

local passed, failed = 0, 0
local function fail(name, msg)
  failed = failed + 1
  io.write(string.format("FAIL %-30s %s\n", name, msg))
end
local function ok(name)
  passed = passed + 1
  io.write(string.format("ok   %s\n", name))
end

local entry = T.readfile(here .. "/multistate/main.lua")
local result = driver.compile_project(entry, "@main.lua", {
  mode = "strict",
  manifest = true,
  optimize = 1,
  read_module = read_module,
  backend = function(m) return { stage = "ir", ir = m } end,
})
local units = emit.units(result.ir, { embed = true })
if #units < 2 then fail("units", "expected separate units, got " .. #units) end
for i, u in ipairs(units) do
  T.writefile(string.format("%s/unit%d.c", workdir, i - 1), u.code)
end

local harness = [[
#include "luanc_rt.h"
#include <stdio.h>

int lnc_aot_run(lnc_state *S);

int main(void) {
  int i;
  for (i = 0; i < 10; i++) {
    lnc_state *A = lnc_newstate();
    lnc_state *B = lnc_newstate();
    lnc_openlibs(A);
    lnc_openlibs(B);
    if (lnc_aot_run(A) != 0) return 1;
    if (lnc_aot_run(B) != 0) return 2;
    /* A closes while B still holds the program (and runs it again). */
    lnc_closestate(A);
    if (lnc_aot_run(B) != 0) return 3;
    lnc_closestate(B);
  }
  printf("multistate harness ok (10 cycles)\n");
  return 0;
}
]]
T.writefile(workdir .. "/harness.c", harness)

local sources = { T.shquote(workdir .. "/harness.c") }
for i = 1, #units do sources[#sources + 1] = T.shquote(string.format("%s/unit%d.c", workdir, i - 1)) end
local cmd = string.format(
  "%s -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -I%s -o %s %s %s/luanc_rt.c %s/luanc_lib.c %s/luanc_co.c %s/luanc_pattern.c -lm",
  cc, T.shquote(runtime), T.shquote(workdir .. "/multistate"), table.concat(sources, " "),
  T.shquote(runtime), T.shquote(runtime), T.shquote(runtime), T.shquote(runtime))
local built, code = T.run(cmd)
if not built then
  fail("build", "C build failed (exit " .. tostring(code) .. "); sources in " .. workdir)
else
  ok("multistate builds")
  local runcmd = string.format("ASAN_OPTIONS=detect_leaks=1 UBSAN_OPTIONS=halt_on_error=1 LUANC_GCSTRESS=2 %s",
    T.shquote(workdir .. "/multistate"))
  local ran, rcode = T.run(runcmd)
  if not ran then
    fail("multistate runs", "exit " .. tostring(rcode))
    local log = T.readfile(workdir .. "/run.log")
    if log then io.write(log) end
  else
    -- the harness prints its own final line; a sanitizer failure exits != 0
    ok("multistate runs")
  end
end

if not keep then T.run("rm -rf " .. T.shquote(workdir)) end
io.write(string.format("%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
