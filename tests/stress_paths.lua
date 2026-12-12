-- Stress campaign for paths with spaces, quotes, Unicode and shell
-- metacharacters, repeated and concurrent. Failing cases are preserved
-- (tree + log) under build/stress-failures/ instead of being hidden.
--
-- usage: lua tests/stress_paths.lua [iterations]

local script = arg and arg[0] or ""
local root = script:match("^(.*)[/\\]tests[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/?.lua;" .. root .. "/src/?.lua;"
  .. root .. "/src/?/init.lua;" .. package.path

local util = require("luamake.util")
local Project = require("luamake.project")
local build = require("luamake.build")

local iterations = tonumber(arg and arg[1] or "") or 12
local run_id = tostring({}):match("0x(%x+)") or tostring(os.time())

local NAMES = {
  "space here",
  "quote ' single",
  'quote " double',
  "unicode é 日本",
  "meta $HOME;echo pwned",
  "parens (x) [y] {z}",
  "amp & hash # bang !",
  "back\\slash",
  "dash - leading",
}

local function write_project(dir)
  util.write_file(dir .. "/xmake.lua", [[
target("app")
    set_kind("binary")
    add_files("main.c")
    add_defines("VALUE=42")
    set_outputdir("build/bin")
]])
  util.write_file(dir .. "/main.c", [[
#include <stdio.h>
int main(void) { printf("%d\n", VALUE); return 0; }
]])
end

local passed, failed = 0, 0
for i = 1, iterations do
  local name = NAMES[(i - 1) % #NAMES + 1]
  local dir = "build/stress/" .. run_id .. "/" .. string.format("%02d %s", i, name)
  util.remove_all(dir, ".")
  write_project(dir)
  require("luamake.glob").invalidate()

  local ok, err = pcall(function()
    local project = Project.new(dir, "xmake.lua"):load()
    build.build(project, { project:get("app") }, { jobs = 2 })
  end)

  local output, run_ok = nil, false
  if ok then
    output = util.exec_capture(util.shell_quote(dir .. "/build/bin/app") .. " 2>&1")
    run_ok = util.trim(output or "") == "42"
  end

  if ok and run_ok then
    passed = passed + 1
    util.remove_all(dir, ".")
  else
    failed = failed + 1
    local preserved = "build/stress-failures/" .. run_id .. "-" .. i
    util.mkdir_p(util.dirname(preserved))
    util.exec("cp -R " .. util.shell_quote(dir) .. " " .. util.shell_quote(preserved))
    util.write_file(preserved .. "/failure.log", table.concat({
      "case: " .. i,
      "path: " .. dir,
      "build error: " .. tostring(err),
      "program output: " .. tostring(output),
      "",
    }, "\n"))
    print(string.format("FAIL case %d (%s) -> %s", i, name, preserved))
  end
end

print(string.format("stress paths [%s]: %d passed, %d failed", run_id, passed, failed))
if failed > 0 then os.exit(1) end
