-- ARM64 cross-build verification for the luamake demo in this directory.
--
-- Environment (acquired locally, never installed system-wide; see
-- docs/portability.md):
--   PATH=$PWD/build/toolchains/arm64/root/usr/bin:$PATH
--   ARM64_SYSROOT=$PWD/build/toolchains/arm64/root
--   qemu-aarch64 on PATH to execute the artifacts
--
--   lua tests/cross/arm64/verify.lua
--
-- Checks: C and C++ compile, static and shared libraries, mixed project with
-- dependencies, ELF machine = AArch64, and real execution under qemu.

local script = arg and arg[0] or "tests/cross/arm64/verify.lua"
local dir = script:match("^(.*)[/\\][^/\\]*$") or "."
local ROOT = dir:gsub("[/\\]tests[/\\]cross[/\\]arm64$", "")
if ROOT == dir or ROOT == "" then ROOT = "." end
package.path = ROOT .. "/?.lua;" .. ROOT .. "/src/?.lua;" .. ROOT .. "/src/?/init.lua;" .. package.path

local util = require("luamake.util")

local SYSROOT = os.getenv("ARM64_SYSROOT")
if not SYSROOT then
  print("SKIP: ARM64_SYSROOT is not set (see docs/portability.md)")
  os.exit(0)
end

local function quote(s) return util.shell_quote(s) end
local LUA = util.interpreter()
local PROJ = "tests/cross/arm64"
local failures = 0

local function run(name, cmd)
  local code = util.exec(cmd)
  print(string.format("%-48s %s", name, code and "ok" or "FAILED"))
  if not code then failures = failures + 1 end
  return code
end

local function elf_machine(path)
  local out = util.exec_capture("file " .. quote(path)) or ""
  return out:find("ARM aarch64", 1, true) ~= nil
end

run("build hello (C)", quote(LUA) .. " bin/luamake -P " .. PROJ .. " build hello_arm64")
run("build static library", quote(LUA) .. " bin/luamake -P " .. PROJ .. " build mathlib")
run("build shared library", quote(LUA) .. " bin/luamake -P " .. PROJ .. " build shared")
run("build mixed app (C + C++)", quote(LUA) .. " bin/luamake -P " .. PROJ .. " build app")

for _, artifact in ipairs({
  PROJ .. "/build/bin/hello_arm64",
  PROJ .. "/build/bin/app",
  PROJ .. "/build/lib/libshared.so",
}) do
  local ok = util.exists(artifact) and elf_machine(artifact)
  print(string.format("%-48s %s", "ELF AArch64: " .. artifact, ok and "ok" or "FAILED"))
  if not ok then failures = failures + 1 end
end
local archive = PROJ .. "/build/lib/libmathlib.a"
local archive_ok = util.exists(archive) and (util.exec_capture("file " .. quote(archive)) or ""):find("ar archive", 1, true) ~= nil
print(string.format("%-48s %s", "archive: " .. archive, archive_ok and "ok" or "FAILED"))
if not archive_ok then failures = failures + 1 end

local out = util.exec_capture(quote(LUA) .. " bin/luamake -P " .. PROJ .. " run app") or ""
local ran = out:find("20 + 22 = 42", 1, true) ~= nil and out:find("doubled is 84", 1, true) ~= nil
print(string.format("%-48s %s", "run app under qemu-aarch64", ran and "ok" or "FAILED"))
if not ran then
  failures = failures + 1
  print(out)
end

print(failures == 0 and "ARM64 verification: 0 failures" or ("ARM64 verification: " .. failures .. " failures"))
os.exit(failures == 0 and 0 or 1)
