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
  spec.os = M.os()
  spec.arch = M.arch()
  return spec
end

M.toolchains = TOOLCHAINS

return M
