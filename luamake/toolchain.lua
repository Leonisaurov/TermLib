-- luamake: host detection and C/C++ toolchains.

local util = require("luamake.util")

local M = {}

local cache = {}

local function capture(cmd)
  local out = util.exec_capture(cmd)
  if not out then return nil end
  out = util.trim(out)
  if out == "" then return nil end
  return out
end

-- One `uname -sm` probe fills both host fields instead of spawning two
-- shells per build; systems without the combined form fall back to the two
-- single probes.
local function detect_host()
  if cache.os and cache.arch then return end
  local sys, machine
  local combined = capture("uname -sm 2>/dev/null")
  if combined then
    sys, machine = combined:match("^(%S+)%s+(%S+)")
  end
  if not sys then sys = capture("uname -s") or "" end
  if not machine then machine = capture("uname -m") or "" end
  local name
  if sys == "Linux" then name = "linux"
  elseif sys == "Darwin" then name = "macosx"
  elseif sys:match("MINGW") or sys:match("MSYS") or sys:match("CYGWIN") then name = "windows"
  elseif sys == "FreeBSD" then name = "freebsd"
  elseif sys:match("BSD") then name = "bsd"
  elseif package.config:sub(1, 1) == "\\" then name = "windows"
  else name = sys:lower() ~= "" and sys:lower() or "unknown" end
  if machine == "x64" or machine == "AMD64" then machine = "x86_64" end
  if machine == "arm64" then machine = "aarch64" end
  if machine == "" then machine = "unknown" end
  cache.os, cache.arch = name, machine
end

--- Host operating system: "linux", "macosx", "windows", ...
function M.os()
  detect_host()
  return cache.os
end

--- Host architecture: "x86_64", "aarch64", ...
function M.arch()
  detect_host()
  return cache.arch
end

-- Resolve an executable on PATH without spawning a shell. Opening
-- "<candidate>/." discriminates a directory from a regular file on POSIX
-- (fopen succeeds on directories). A non-executable regular file in PATH is
-- returned like `command -v` would (both then fail at exec time); the common
-- case avoids one shell process per toolchain lookup.
local which_cache = {}

function M.which(program)
  if which_cache[program] ~= nil then
    local cached = which_cache[program]
    if cached == false then return nil end
    return cached
  end
  local found
  if program:find("[/\\]") then
    local f = io.open(program, "rb")
    if f then f:close(); found = program end
  else
    for dir in (os.getenv("PATH") or ""):gmatch("[^:]+") do
      local candidate = dir .. "/" .. program
      local f = io.open(candidate, "rb")
      if f then
        local as_dir = io.open(candidate .. "/.", "r")
        if as_dir then
          as_dir:close()
          f:close()
        else
          f:close()
          found = candidate
          break
        end
      end
    end
  end
  if not found then
    -- Unusual environments (no PATH, MSYS path syntax): keep the shell probe.
    found = capture("command -v " .. util.shell_quote(program))
  end
  which_cache[program] = found or false
  return found
end

local TOOLCHAINS = {
  gcc = { cc = "gcc", cxx = "g++", ar = "ar" },
  clang = { cc = "clang", cxx = "clang++", ar = "ar" },
}

--- Resolve a cross-compiler triple such as "aarch64-linux-gnu" by looking for
--- `<prefix>-gcc`, `<prefix>-g++` and `<prefix>-ar` on PATH.
function M.cross(prefix)
  local cc = M.which(prefix .. "-gcc")
  if not cc then return nil end
  return {
    cc = cc,
    cxx = M.which(prefix .. "-g++") or M.which(prefix .. "-c++") or cc,
    ar = M.which(prefix .. "-ar") or "ar",
    name = prefix,
  }
end

--- Resolve the toolchain for a target/project.
-- Priority: target.set_toolchains > project.set_toolchains > CC/CXX env >
-- gcc (if installed) > clang (if installed). A toolchain name may be "gcc",
-- "clang", a cross triple found on PATH (e.g. "aarch64-linux-gnu") or a table
-- {cc=, cxx=, ar=} for a fully custom toolchain.
function M.resolve(project, target)
  local name = target and target.toolchain or project.toolchain
  local spec
  if type(name) == "table" then
    if not name.cc then
      error("luamake: custom toolchain table needs a 'cc' field", 0)
    end
    spec = {
      cc = name.cc,
      cxx = name.cxx or name.cc,
      ar = name.ar or "ar",
      name = name.name or "custom",
    }
  elseif name then
    spec = TOOLCHAINS[name]
    if spec then
      spec = { cc = spec.cc, cxx = spec.cxx, ar = spec.ar, name = name }
    else
      spec = M.cross(name)
      if not spec then
        error("luamake: unknown toolchain '" .. tostring(name)
          .. "' (tried gcc, clang and the cross prefix '" .. tostring(name)
          .. "-gcc' on PATH)", 0)
      end
    end
  else
    local cc = os.getenv("CC")
    if cc then
      spec = { cc = cc, cxx = os.getenv("CXX") or "c++", ar = os.getenv("AR") or "ar", name = "env" }
    elseif M.which("gcc") then
      spec = { cc = "gcc", cxx = "g++", ar = "ar", name = "gcc" }
    elseif M.which("clang") then
      spec = { cc = "clang", cxx = "clang++", ar = "ar", name = "clang" }
    else
      error("luamake: no C compiler found (install gcc or clang, or set CC)", 0)
    end
  end
  spec.shared = "-shared"
  spec.pic = "-fPIC"
  -- Host probes are lazy: a conventional C build never asks for os/arch and
  -- should not spawn `uname` on every no-op build.
  setmetatable(spec, { __index = function(_, key)
    if key == "os" then return M.os() end
    if key == "arch" then return M.arch() end
    return nil
  end })
  return spec
end

M.toolchains = TOOLCHAINS

return M
