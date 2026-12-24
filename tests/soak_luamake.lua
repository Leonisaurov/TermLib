-- Reproducible luamake soak campaign.
--
--   lua tests/soak_luamake.lua [seconds] [seed]
--
-- Cycles real build scenarios against fixtures for a fixed duration and
-- checks the observable invariants after each one: the produced binary runs
-- and prints the expected value, failed builds really fail and recover,
-- concurrent builds do not corrupt each other, corrupt caches rebuild,
-- interrupted builds leave no process or temporary file behind, and special
-- paths work. Reports operations, Lua heap and process RSS.
--
-- Exit status is 1 when any scenario failed, a scenario never ran, or the Lua
-- heap grew beyond max(2 MB, 50 %). RSS is reported for information only
-- (allocator retention is not a live-object signal).
--
-- Scope note: install/uninstall of packages is exercised by
-- tests/test_package.lua and the package flows; this campaign focuses on
-- build-engine stability.

local script = arg and arg[0] or ""
local root = script:match("^(.*)[/\\]tests[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;"
  .. root .. "/?.lua;" .. package.path

local util = require("luamake.util")
local Project = require("luamake.project")
local build = require("luamake.build")
local objcache = require("luamake.objcache")

local seconds = tonumber(arg and arg[1]) or 60
local seed = tonumber(arg and arg[2]) or 1234
local interp = (arg and arg[-1]) or os.getenv("LUA") or "lua"
local ROOT = util.absolute(root)
local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())
local BASE = util.join(ROOT, "build/tests/soak-luamake/run-" .. RUN_ID)
util.mkdir_p(BASE)

local function rand(n)
  seed = (seed * 1103515245 + 12345) % 2147483648
  return seed % n
end

local XMAKE = [[
set_project("soak")

target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_includedirs("src")
    set_outputdir("build/bin")
%s
]]

local MAIN_C = [[
#include <stdio.h>
#include "value.h"
int main(void) {
#ifdef EXTRA
    printf("%d %d\n", VALUE, EXTRA);
#else
    printf("%d\n", VALUE);
#endif
    return 0;
}
]]

local function path(name)
  return util.join(BASE, name)
end

local function setup(name, value, extra)
  local dir = path(name)
  util.remove_all(dir, BASE)
  util.mkdir_p(util.join(dir, "src"))
  util.write_file(util.join(dir, "src/value.h"),
    string.format("#ifndef VALUE_H\n#define VALUE_H\n#define VALUE %d\n#endif\n", value))
  util.write_file(util.join(dir, "src/main.c"), MAIN_C)
  local extra_line = extra and string.format('    add_defines("EXTRA=%d")', extra) or ""
  util.write_file(util.join(dir, "xmake.lua"), string.format(XMAKE, extra_line))
  return dir
end

local function build_dir(dir, opts)
  require("luamake.glob").invalidate()
  local ok, err = pcall(function()
    local project = Project.new(dir, "xmake.lua"):load()
    build.build(project, { project:get("app") }, opts or { jobs = 2 })
  end)
  return ok, err
end

--- Remove build outputs and the incremental cache, keeping any external
-- object cache: this is the "fresh tree, warm cache" case.
local function wipe_outputs(dir)
  util.remove_all(util.join(dir, "build"), dir)
  os.remove(util.join(dir, ".luamake/cache.lua"))
end

local function run_binary(dir)
  return util.trim(util.exec_capture(
    "cd " .. util.shell_quote(dir) .. " && ./build/bin/app 2>&1") or "")
end

local function find_files(dir, pattern)
  local out = {}
  local listing = util.exec_capture("find " .. util.shell_quote(dir) .. " " .. pattern .. " 2>/dev/null")
  for line in (listing or ""):gmatch("[^\n]+") do out[#out + 1] = line end
  return out
end

--- PIDs whose command line mentions `dir` (leftover builds), excluding the
-- inspection command itself.
local function orphan_pids(dir)
  local out = {}
  local listing = util.exec_capture("ps -eo pid=,args= 2>/dev/null") or ""
  for line in listing:gmatch("[^\n]+") do
    local pid, args = line:match("^%s*(%d+)%s+(.*)$")
    if pid and args and args:find(dir, 1, true) and not args:find("ps -eo", 1, true) then
      out[#out + 1] = pid
    end
  end
  return out
end

--- Orphan PIDs after a bounded wait: a terminated build's children die
-- asynchronously; checking the instant the signal returns is a race. A child
-- that is really stuck stays and is reported.
local function wait_orphans(dir, tries)
  local orphans = orphan_pids(dir)
  for _ = 1, tries or 25 do
    if #orphans == 0 then break end
    util.exec_capture("sleep 0.2")
    orphans = orphan_pids(dir)
  end
  return orphans
end

local scenarios = {}

local function scenario(name, fn)
  scenarios[#scenarios + 1] = { name = name, run = fn, passes = 0, failures = {} }
end

scenario("incremental build, source and header edits", function()
  local dir = setup("incremental", 1)
  local ok, err = build_dir(dir)
  if not ok then return false, "first build: " .. tostring(err) end
  if run_binary(dir) ~= "1" then return false, "first output" end
  ok, err = build_dir(dir) -- no-op
  if not ok then return false, "no-op build: " .. tostring(err) end
  if run_binary(dir) ~= "1" then return false, "no-op output changed" end
  util.write_file(util.join(dir, "src/value.h"),
    "#ifndef VALUE_H\n#define VALUE_H\n#define VALUE 2\n#endif\n")
  ok, err = build_dir(dir)
  if not ok then return false, "header rebuild: " .. tostring(err) end
  if run_binary(dir) ~= "2" then return false, "header change was not rebuilt" end
  util.write_file(util.join(dir, "src/main.c"), MAIN_C .. "\n/* touched */\n")
  ok, err = build_dir(dir)
  if not ok then return false, "source rebuild: " .. tostring(err) end
  if run_binary(dir) ~= "2" then return false, "source rebuild output" end
  return true
end)

scenario("flag change rebuilds", function()
  local dir = setup("flags", 1, 7)
  local ok, err = build_dir(dir)
  if not ok then return false, "first build: " .. tostring(err) end
  if run_binary(dir) ~= "1 7" then return false, "first output" end
  setup("flags", 1, 9)
  ok, err = build_dir(dir)
  if not ok then return false, "flag rebuild: " .. tostring(err) end
  if run_binary(dir) ~= "1 9" then return false, "flag change was not rebuilt" end
  return true
end)

scenario("failed compile then recovery", function()
  local dir = setup("failed", 3)
  local source = util.read_file(util.join(dir, "src/main.c"))
  util.write_file(util.join(dir, "src/main.c"), "this is not C;\n")
  local ok = build_dir(dir)
  if ok then return false, "a broken source built successfully" end
  util.write_file(util.join(dir, "src/main.c"), source)
  ok = build_dir(dir)
  if not ok then return false, "recovery build failed" end
  if run_binary(dir) ~= "3" then return false, "recovery output" end
  return true
end)

scenario("corrupt cache recovers", function()
  local dir = setup("cache", 4)
  local ok = build_dir(dir)
  if not ok then return false, "first build" end
  util.write_file(util.join(dir, ".luamake/cache.lua"), "this is not lua {{{\n")
  ok = build_dir(dir)
  if not ok then return false, "build with a corrupt cache failed" end
  if run_binary(dir) ~= "4" then return false, "output after cache recovery" end
  return true
end)

scenario("paths with spaces and unicode", function()
  local dir = path("dir with spaces/üñï")
  util.remove_all(dir, BASE)
  util.mkdir_p(util.join(dir, "src"))
  util.write_file(util.join(dir, "src/value.h"), "#define VALUE 5\n")
  util.write_file(util.join(dir, "src/main.c"), MAIN_C)
  util.write_file(util.join(dir, "xmake.lua"), string.format(XMAKE, ""))
  local ok, err = build_dir(dir)
  if not ok then return false, "build: " .. tostring(err) end
  if run_binary(dir) ~= "5" then return false, "output" end
  return true
end)

scenario("interrupted build leaves nothing behind", function()
  local dir = setup("interrupted", 6)
  local command = interp .. " " .. util.shell_quote(util.join(ROOT, "bin/luamake"))
    .. " -P " .. util.shell_quote(dir) .. " build"
  util.exec_capture("timeout -s TERM 0.15 " .. command .. " 2>&1")
  local orphans = wait_orphans(dir)
  local leftovers = find_files(dir, "-name '*.tmp*' -o -name '*.rsp'")
  if #leftovers > 0 then return false, "temporary files left: " .. leftovers[1] end
  if #orphans > 0 then return false, "orphan processes: " .. table.concat(orphans, ",") end
  local ok = build_dir(dir)
  if not ok then return false, "build after the interruption failed" end
  if run_binary(dir) ~= "6" then return false, "output after interruption" end
  return true
end)

scenario("concurrent builds of the same project", function()
  local dir = setup("concurrent", 7)
  local command = interp .. " " .. util.shell_quote(util.join(ROOT, "bin/luamake"))
    .. " -P " .. util.shell_quote(dir) .. " build 2>&1"
  local first = io.popen(command, "r")
  local second = io.popen(command, "r")
  if not first or not second then return false, "cannot spawn builds" end
  first:read("*a")
  second:read("*a")
  first:close()
  second:close()
  local ok = build_dir(dir)
  if not ok then return false, "post-concurrency build failed" end
  if run_binary(dir) ~= "7" then return false, "output after concurrent builds" end
  return true
end)

scenario("concurrent builds of independent projects", function()
  local a = setup("independent-a", 8)
  local b = setup("independent-b", 9)
  local command = function(dir)
    return interp .. " " .. util.shell_quote(util.join(ROOT, "bin/luamake"))
      .. " -P " .. util.shell_quote(dir) .. " build 2>&1"
  end
  local first = io.popen(command(a), "r")
  local second = io.popen(command(b), "r")
  if not first or not second then return false, "cannot spawn builds" end
  first:read("*a")
  second:read("*a")
  first:close()
  second:close()
  if run_binary(a) ~= "8" then return false, "project a output" end
  if run_binary(b) ~= "9" then return false, "project b output" end
  return true
end)

scenario("object cache reuse and recovery", function()
  local dir = setup("objcache", 10)
  local cache_root = path("objcache-local")
  util.remove_all(cache_root, BASE)
  local cache = objcache.new{ root = cache_root, verify = "sha256" }
  local ok, err = build_dir(dir, { jobs = 2, objcache_instance = cache })
  if not ok then return false, "first build: " .. tostring(err) end
  if run_binary(dir) ~= "10" then return false, "first output" end
  wipe_outputs(dir)
  local hits = cache.stats.hits
  ok, err = build_dir(dir, { jobs = 2, objcache_instance = cache })
  if not ok then return false, "cached build: " .. tostring(err) end
  if cache.stats.hits <= hits then return false, "no object reused after a clean tree" end
  if run_binary(dir) ~= "10" then return false, "output after cache reuse" end
  -- a corrupted entry must be rejected, never linked
  local entry = cache:entries()[1]
  if not entry then return false, "cache is empty" end
  util.write_file(util.join(entry.dir, "data"), "corrupt object")
  wipe_outputs(dir)
  ok, err = build_dir(dir, { jobs = 2, objcache_instance = cache })
  if not ok then return false, "build after corruption: " .. tostring(err) end
  if cache.stats.rejected == 0 then return false, "corrupt entry was not rejected" end
  if run_binary(dir) ~= "10" then return false, "output after corruption recovery" end
  return true
end)

scenario("concurrent builds sharing an object cache", function()
  local a = setup("shared-a", 11)
  local b = setup("shared-b", 12)
  local shared = path("objcache-concurrent")
  util.remove_all(shared, BASE)
  local luamake = util.join(ROOT, "bin/luamake")
  local command = function(dir)
    return interp .. " " .. util.shell_quote(luamake) .. " -P " .. util.shell_quote(dir)
      .. " --objcache --objcache-dir=" .. util.shell_quote(shared) .. " build 2>&1"
  end
  local first = io.popen(command(a), "r")
  local second = io.popen(command(b), "r")
  if not first or not second then return false, "cannot spawn builds" end
  first:read("*a")
  second:read("*a")
  first:close()
  second:close()
  if run_binary(a) ~= "11" then return false, "project a output" end
  if run_binary(b) ~= "12" then return false, "project b output" end
  local cache = objcache.new{ root = shared }
  if #cache:entries() < 2 then return false, "shared cache kept no entries" end
  return true
end)

-- Debugging hook: SOAK_SCENARIO=<substring> runs that scenario once.
local only = os.getenv("SOAK_SCENARIO")
if only then
  for _, entry in ipairs(scenarios) do
    if entry.name:find(only, 1, true) then
      print("running: " .. entry.name)
      local ok, detail = entry.run()
      print(ok and "OK" or ("FAIL: " .. tostring(detail)))
      os.exit(ok and 0 or 1)
    end
  end
  print("no scenario matches " .. only)
  os.exit(2)
end

local function rss_kb()
  local f = io.open("/proc/self/status", "r")
  if not f then return nil end
  local value
  for line in f:lines() do
    local kb = line:match("^VmRSS:%s+(%d+)")
    if kb then value = tonumber(kb) end
  end
  f:close()
  return value
end

local function heap_kb()
  collectgarbage("collect")
  return collectgarbage("count")
end

local heap_start = heap_kb()
local rss_start = rss_kb() or 0
local operations = 0
local failures = 0
local function run_entry(entry)
  if os.getenv("SOAK_VERBOSE") then
    io.stderr:write(string.format("op %d: %s\n", operations, entry.name))
  end
  local ok, detail = entry.run()
  operations = operations + 1
  if ok then
    entry.passes = entry.passes + 1
  else
    failures = failures + 1
    entry.failures[#entry.failures + 1] = tostring(detail)
  end
end
local started = os.time()
-- One deterministic round first: every scenario runs at least once even on a
-- slow interpreter, so a bounded campaign never fails for coverage alone.
for _, entry in ipairs(scenarios) do run_entry(entry) end
while os.time() - started < seconds do
  run_entry(scenarios[rand(#scenarios) + 1])
end
local heap_end = heap_kb()
local rss_end = rss_kb() or 0

print(string.format("luamake soak: %.1f s, %d operations, seed %d", seconds, operations, seed))
local never_ran = 0
for _, entry in ipairs(scenarios) do
  if entry.passes == 0 then never_ran = never_ran + 1 end
  local status = (#entry.failures == 0 and entry.passes > 0) and "PASS" or "FAIL"
  print(string.format("  %s %-45s %d passes", status, entry.name, entry.passes))
  for _, failure in ipairs(entry.failures) do
    print("       " .. failure)
  end
end
print(string.format("heap KB: first %.0f last %.0f | RSS KB: first %d last %d (RSS is reported, not a pass criterion)",
  heap_start, heap_end, rss_start, rss_end))
util.remove_all(BASE, BASE)
local heap_growth = heap_end - heap_start
local heap_limit = math.max(2048, heap_start * 0.5)
if failures > 0 then
  print(string.format("FAIL: %d failed operations", failures))
  os.exit(1)
end
if never_ran > 0 then
  print(string.format("FAIL: %d scenario(s) never ran (campaign too short?)", never_ran))
  os.exit(1)
end
if heap_growth > heap_limit then
  print(string.format("FAIL: heap grew %.0f KB (limit %.0f KB)", heap_growth, heap_limit))
  os.exit(1)
end
print(string.format("OK: every scenario passed at least once, no operation failed, heap growth %.0f KB", heap_growth))
