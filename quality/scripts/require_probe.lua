-- Probe: is each standard-library module resolvable by `require`?
-- LuaNC resolves require statically in strict mode, so a standard module
-- that is not registered is a compile-time rejection, not a runtime nil.
-- usage: lua5.4 quality/scripts/require_probe.lua
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path

local lab = require("lab")
local work = lab.workdir("require-probe")
lab.scratch = work
lab.mkdirp(work .. "/build")

local modules = {
  "math", "string", "table", "os", "io", "utf8", "coroutine", "package",
  "debug", "bit32",
}
local failed = 0
for _, name in ipairs(modules) do
  local file = work .. "/req_" .. name .. ".lua"
  lab.writefile(file, string.format("local m = require(%q)\nprint(type(m))\n", name))
  local exe, err = lab.compile(file, { level = 1, outdir = work .. "/build" })
  if not exe then
    failed = failed + 1
    local stage = (err or ""):match(":%d+:%d+: (%a+):") or "?"
    print(string.format("%-10s COMPILE_ERROR %s (%s)", name, stage,
      (err or ""):gsub("%s+", " "):sub(1, 140)))
  else
    local rc, out = lab.run_exe(exe)
    print(string.format("%-10s rc=%d out=%s", name, rc, out:gsub("%s+$", "")))
  end
end
os.execute("rm -rf " .. lab.shquote(work))
print(string.format("\n%d/%d modules rejected at compile time", failed, #modules))
os.exit(failed == 0 and 0 or 1)
