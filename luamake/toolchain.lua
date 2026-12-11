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

--- Host operating system: "linux", "macosx", "windows", ...
function M.os()
  if cache.os then return cache.os end
  local uname = capture("uname -s") or ""
  local name
  if uname == "Linux" then name = "linux"
  elseif uname == "Darwin" then name = "macosx"
  elseif uname:match("MINGW") or uname:match("MSYS") or uname:match("CYGWIN") then name = "windows"
  elseif uname == "FreeBSD" then name = "freebsd"
  elseif uname:match("BSD") then name = "bsd"
  elseif package.config:sub(1, 1) == "\\" then name = "windows"
  else name = uname:lower() ~= "" and uname:lower() or "unknown" end
  cache.os = name
  return name
end

--- Host architecture: "x86_64", "aarch64", ...
function M.arch()
  if cache.arch then return cache.arch end
  local arch = capture("uname -m") or "unknown"
  if arch == "x64" or arch == "AMD64" then arch = "x86_64" end
  if arch == "arm64" then arch = "aarch64" end
  cache.arch = arch
  return arch
end

function M.which(program)
  local out = capture("command -v " .. util.shell_quote(program))
  return out
end

local TOOLCHAINS = {
  gcc = { cc = "gcc", cxx = "g++", ar = "ar" },
  clang = { cc = "clang", cxx = "clang++", ar = "ar" },
}

--- Resolve the toolchain for a target/project.
-- Priority: target.set_toolchains > project.set_toolchains > CC/CXX env >
-- gcc (if installed) > clang (if installed).
function M.resolve(project, target)
  local name = target and target.toolchain or project.toolchain
  local spec
  if name then
    spec = TOOLCHAINS[name]
    if not spec then
      error("luamake: unknown toolchain '" .. tostring(name)
        .. "' (supported: gcc, clang)", 0)
    end
    spec = { cc = spec.cc, cxx = spec.cxx, ar = spec.ar, name = name }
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
  spec.os = M.os()
  spec.arch = M.arch()
  return spec
end

M.toolchains = TOOLCHAINS

return M
