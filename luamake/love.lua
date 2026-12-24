-- LOVE Native: the LuaMake side of the LÖVE contract.
--
-- The contract is published by the Interop front
-- (compiler/interop/LUAMAKE_LOVE.md). LÖVE is explicit and experimental:
-- set_framework("love") or --framework=love, never an auto-detected default.
-- This module owns discovery, manifest validation, engine/SDK detection,
-- the module graph, the target plan, the lifecycle orchestration
-- (init/check/build/run/package) and diagnostics.  The authentic engine,
-- the AOT registry generator and the packaging scripts are the Interop
-- SDK's tools, called from here; LuaMake never reimplements them.

local util = require("luamake.util")
local evaluator = require("luamake.evaluator")

local M = {}

M.MANIFEST = "love.project.lua"
M.FORMAT = "luanc-love-project"
M.VERSION = 1

-- The accepted product ABI (D-016, DYNABI 6).  The check verifies that the
-- compiler's DYNABI and the runtime's LNC_DYNABI agree with this value.
M.ACCEPTED_ABI = "luanc-dynamic-6"

-- Targets of the plan, in dependency order (LUAMAKE_LOVE.md, target graph).
M.TARGETS = { "love_engine", "love_aot", "love_game", "love_assets", "love_package" }

-- Android Native LOVE (experimental, opt-in): supported ABIs and their
-- target-arch token in the AOT build identity.
M.ANDROID_ABIS = { "arm64-v8a", "x86_64" }
M.ANDROID_ARCH = { ["arm64-v8a"] = "arm64", ["x86_64"] = "x86_64" }
M.ANDROID_TOOLS = {
  "love/android/love_android_build.sh",
  "love/android/audit_love_android.sh",
  "love/android/love_android_package.sh",
  "love/android/love_android_run.sh",
  "love/android/patches/0001-love-android-luanc.patch",
  "love/android/patches/0002-love-android-project.patch",
  "love/android/patches/0003-sdl-android-luanc-jni-proxy.patch",
}

--- Normalize an Android ABI selection ("all" -> both ABIs).  Returns nil
-- for an unsupported value (the caller reports the diagnostic).
function M.android_abi_list(spec)
  if spec == nil or spec == "" or spec == "all" then
    return { "arm64-v8a", "x86_64" }
  end
  local s = tostring(spec):lower()
  if s == "arm64-v8a" or s == "arm64" or s == "aarch64" then return { "arm64-v8a" } end
  if s == "x86_64" or s == "amd64" then return { "x86_64" } end
  return nil
end

local function fail(fmt, ...)
  error(string.format(fmt, ...), 0)
end

--- Host platform, normalized for manifests: linux, macos, windows.
-- Windows MSYS2/MINGW builds have no io.popen; detect them from the
-- environment before any shell probe.
function M.host_os()
  if os.getenv("MSYSTEM") or os.getenv("OS") == "Windows_NT"
    or package.config:sub(1, 1) == "\\" then
    return "windows"
  end
  local ok, out = pcall(util.exec_capture, "uname -s 2>/dev/null")
  local uname = ok and util.trim(out or "") or ""
  if uname == "Darwin" then return "macos" end
  if uname == "Linux" then return "linux" end
  if uname:match("MINGW") or uname:match("MSYS") or uname:match("CYGWIN") then
    return "windows"
  end
  if uname ~= "" then return uname:lower() end
  return "linux"
end

local function normalize_os(name)
  name = tostring(name):lower()
  if name == "osx" or name == "darwin" or name == "mac" or name == "macos" then return "macos" end
  if name == "win" or name == "win32" or name == "windows" or name == "mingw" then return "windows" end
  return name
end

local function normalize_arch(name)
  name = tostring(name):lower()
  if name == "amd64" or name == "x64" or name == "x86_64" then return "x86_64" end
  if name == "aarch64" or name == "arm64" then return "arm64" end
  return name
end

--- Host architecture, normalized (x86_64 or arm64).
function M.host_arch()
  if M.host_os() == "windows" then
    local arch = (os.getenv("MSYSTEM_CARCH") or os.getenv("PROCESSOR_ARCHITECTURE") or ""):lower()
    if arch:match("arm64") or arch:match("aarch64") then return "arm64" end
    return "x86_64"
  end
  local ok, out = pcall(util.exec_capture, "uname -m 2>/dev/null")
  local uname = ok and util.trim(out or "") or ""
  return uname ~= "" and normalize_arch(uname) or "unknown"
end

-- True when a command exists, without io.popen (PATH scan first, shell probe
-- as a fallback for platforms where the environment has no PATH entry).
local function tool_exists(name)
  name = tostring(name)
  if name:find("[/\\]") then return util.exists(name) end
  local path = os.getenv("PATH") or ""
  local dirs = {}
  if path:find(";", 1, true) then
    for dir in path:gmatch("[^;]+") do dirs[#dirs + 1] = dir end
  else
    for dir in path:gmatch("[^:]+") do dirs[#dirs + 1] = dir end
  end
  local names = { name }
  if not name:lower():match("%.exe$") then
    names[#names + 1] = name .. ".exe"
    names[#names + 1] = name .. ".cmd"
    names[#names + 1] = name .. ".bat"
  end
  for _, dir in ipairs(dirs) do
    for _, candidate in ipairs(names) do
      if util.exists(util.join(dir, candidate)) then return true end
    end
  end
  local ok, found = pcall(util.exec, "command -v " .. util.shell_quote(name) .. " >/dev/null 2>&1")
  return ok and found or false
end

--- A directory is a LÖVE game when main.lua exists (or an explicit game path
-- is given). conf.lua is the optional `conf` module.
function M.discover(dir)
  dir = dir or "."
  if not util.is_dir(dir) then fail("love: %s is not a directory", dir) end
  if not util.exists(util.join(dir, "main.lua")) then
    fail("love: %s is not a LÖVE project (main.lua not found)", dir)
  end
  return {
    dir = dir,
    entry = "main.lua",
    conf = util.exists(util.join(dir, "conf.lua")) and "conf.lua" or nil,
  }
end

--- Read and validate love.project.lua next to the game. Returns nil when the
-- game has no manifest (the ad-hoc form of the AOT tool).
function M.load_manifest(game_dir)
  local path = util.join(game_dir, M.MANIFEST)
  if not util.exists(path) then return nil end
  local manifest = evaluator.load_data(util.read_file(path) or "", "@" .. path)
  if type(manifest) ~= "table" then fail("love: %s: expected a table", path) end
  if manifest.format ~= M.FORMAT then
    fail("love: %s: expected format %q, got %q", path, M.FORMAT, tostring(manifest.format))
  end
  if tonumber(manifest.version) ~= M.VERSION then
    fail("love: %s: unsupported manifest version %s (expected %d)",
      path, tostring(manifest.version), M.VERSION)
  end
  return manifest
end

--- The authentic LÖVE source tree. The manifest may pin the engine version
-- and commit; a git checkout is checked against them, and a mismatch is an
-- error (never a silent fallback).
function M.engine_source(path, manifest)
  path = path or "deps/love"
  if not util.is_dir(path) or not util.exists(util.join(path, "src/love.cpp")) then
    fail("love: engine source not found at %s", path)
  end
  local engine = (manifest and manifest.engine) or {}
  if engine.love_commit and util.exec("command -v git >/dev/null 2>&1")
    and util.is_dir(util.join(path, ".git")) then
    local head = util.trim(util.exec_capture("git -C " .. util.shell_quote(path)
      .. " rev-parse HEAD 2>/dev/null") or "")
    if head ~= "" and head:sub(1, #engine.love_commit) ~= engine.love_commit then
      fail("love: engine at %s is %s, the manifest pins %s", path, head, engine.love_commit)
    end
  end
  return path
end

--- The LuaNC Native SDK tree (source tree compiler/interop or an installed
-- prefix).  A missing tree is a diagnostic naming the path.
function M.sdk_root(path)
  path = path or "compiler/interop"
  if not util.is_dir(path) then
    fail("love: LuaNC Native SDK not found at %s", path)
  end
  return path
end

--- Where the SDK's components live, in both supported layouts:
-- * source tree: <sdk> = <repo>/compiler/interop, runtime at ../src/luanc/...
-- * installed prefix: <sdk>/runtime, <sdk>/share/luanc/src, <sdk>/include, ...
function M.sdk_info(sdk)
  sdk = sdk or os.getenv("LUANC_INTEROP_DIR") or "compiler/interop"
  local info = {
    root = sdk,
    tools_expected = { "tools/love_aot.lua", "tools/love_native_cli.lua",
      "tools/install_sdk.sh", "love/love_native_build.sh",
      "love/package_love_native.sh" },
  }
  local version_text = util.read_file(util.join(sdk, "VERSION"))
  if version_text then
    info.sdk_version = version_text:match("sdk%s+([^\n]+)")
    info.sdk_abi = version_text:match("abi%s+([^\n]+)")
  end
  local layouts = {
    {
      name = "source",
      runtime = util.join(sdk, "../src/luanc/backend/c/runtime"),
      compiler_root = util.join(sdk, ".."),
      include = util.join(sdk, "include"),
      sdk_src = util.join(sdk, "src"),
      doc = sdk,
    },
    {
      name = "prefix",
      runtime = util.join(sdk, "runtime"),
      compiler_root = util.join(sdk, "share/luanc"),
      include = util.join(sdk, "include"),
      sdk_src = util.join(sdk, "src"),
      doc = util.join(sdk, "doc"),
    },
  }
  local layout
  for _, cand in ipairs(layouts) do
    if util.exists(util.join(cand.runtime, "luanc_rt.h"))
      or util.exists(util.join(cand.compiler_root, "src/luanc/backend/c/emit.lua")) then
      layout = cand
      break
    end
  end
  layout = layout or layouts[1]
  info.layout = layout.name
  info.runtime_dir = layout.runtime
  info.compiler_root = layout.compiler_root
  info.include_dir = layout.include
  info.emit_path = util.join(layout.compiler_root, "src/luanc/backend/c/emit.lua")
  info.rt_c_path = util.join(layout.runtime, "luanc_rt.c")
  info.rt_h_path = util.join(layout.runtime, "luanc_rt.h")
  if not info.sdk_version then
    local lnc = util.read_file(util.join(layout.include, "luanc/lnc.h"))
    if lnc then
      info.sdk_version = lnc:match('#define%s+LNC_SDK_VERSION%s+"([^"]+)"')
      info.sdk_abi = info.sdk_abi or lnc:match("#define%s+LNC_ABI_VERSION%s+(%d+)")
    end
  end
  local emit_src = util.read_file(info.emit_path)
  info.dynabi = emit_src and emit_src:match('M%.DYNABI%s*=%s*"([^"]+)"') or nil
  local rt_src = util.read_file(info.rt_c_path)
  info.runtime_abi = rt_src and rt_src:match('#define%s+LNC_DYNABI%s+"([^"]+)"') or nil
  local sig_path = util.join(layout.compiler_root, "src/luanc/backend/c/signature.lua")
  local sig_src = util.read_file(sig_path)
  if sig_src and util.exists(info.rt_h_path) then
    local load_string = loadstring or load
    local chunk = load_string(sig_src, "@" .. sig_path)
    if chunk then
      local ok, sigmod = pcall(chunk)
      if ok and type(sigmod) == "table" and sigmod.runtime then
        local ok2, sig = pcall(sigmod.runtime, info.runtime_dir, sigmod.SOURCES)
        if ok2 then info.runtime_signature = sig end
      end
    end
  end
  return info
end

-- Tools the LuaMake lifecycle calls (LUAMAKE_LOVE.md).  LuaMake only reports
-- whether they are present; it never reimplements them.
M.TOOLS = {
  { name = "aot", path = "tools/love_aot.lua" },
  { name = "cli", path = "tools/love_native_cli.lua" },
  { name = "install", path = "tools/install_sdk.sh" },
  { name = "build", path = "love/love_native_build.sh" },
  { name = "package", path = "love/package_love_native.sh" },
}

--- Presence of each Interop tool under `sdk`, in a fixed order.
function M.toolchain(sdk)
  local out = {}
  for _, tool in ipairs(M.TOOLS) do
    local path = util.join(sdk, tool.path)
    out[#out + 1] = { name = tool.name, path = path, found = util.exists(path) }
  end
  return out
end

local STDLIB = {}
for _, name in ipairs({ "coroutine", "debug", "io", "math", "os", "package",
  "string", "table", "utf8", "bit", "jit", "ffi" }) do
  STDLIB[name] = true
end

local function is_engine_module(name)
  return name == "love" or name:match("^love%.") ~= nil
end

local function module_path(game_dir, name)
  local rel = name:gsub("%.", "/")
  for _, candidate in ipairs({ rel .. ".lua", rel .. "/init.lua" }) do
    local path = util.join(game_dir, candidate)
    if util.exists(path) then return path end
  end
  return nil
end

-- Every require and love.filesystem.load of a file, with its line.
local function dependencies_of(path)
  local deps = {}
  local text = util.read_file(path) or ""
  local line = 0
  for source in (text .. "\n"):gmatch("([^\n]*)\n") do
    line = line + 1
    local code = source:gsub("%-%-.*$", "")
    for name in code:gmatch("require%s*%(?%s*[\"']([^\"']+)[\"']") do
      deps[#deps + 1] = { kind = "require", name = name, line = line }
    end
    for name in code:gmatch("love%.filesystem%.load%s*%(?%s*[\"']([^\"']+)[\"']") do
      deps[#deps + 1] = { kind = "load", name = name, line = line }
    end
  end
  return deps
end

--- True when path is inside one of the absolute prefixes.
local function under_any(path, prefixes)
  path = util.absolute(path)
  for _, prefix in ipairs(prefixes or {}) do
    prefix = util.absolute(prefix)
    if path == prefix or path:sub(1, #prefix + 1) == prefix .. "/" then return true end
  end
  return false
end
M.under_any = under_any

--- Module graph of the game: the compiled set and the dependency edges.
-- require names are the relative path without extension; an unresolved
-- require is an error unless it names an engine module or a standard
-- library (LUAMAKE_LOVE.md, rule 2).  `exclude` is a list of absolute
-- directories that are not game content (the engine checkout, the build
-- directory).
function M.module_graph(game_dir, manifest, exclude)
  local modules = {}
  local seen = {}
  if manifest and manifest.modules then
    for _, rel in ipairs(manifest.modules) do
      local path = util.join(game_dir, rel)
      if not util.exists(path) then fail("love: manifest module %s not found", rel) end
      if not seen[rel] then seen[rel] = true; modules[#modules + 1] = rel end
    end
  else
    local prefix = util.absolute(game_dir) .. "/"
    for _, path in ipairs(util.list_files(game_dir)) do
      local abs = util.absolute(path)
      local rel = abs:sub(1, #prefix) == prefix and abs:sub(#prefix + 1) or abs
      if rel:match("%.lua$") and rel ~= M.MANIFEST and not under_any(abs, exclude) then
        modules[#modules + 1] = rel
      end
    end
  end
  local errors, edges = {}, {}
  for _, rel in ipairs(modules) do
    for _, dep in ipairs(dependencies_of(util.join(game_dir, rel))) do
      local resolved
      if dep.kind == "require" then
        if is_engine_module(dep.name) or STDLIB[dep.name:match("^([%w_]+)")] then
          resolved = "external"
        else
          resolved = module_path(game_dir, dep.name)
          if resolved then
            resolved = util.relative(game_dir, resolved)
            if not seen[resolved] then
              errors[#errors + 1] = string.format("%s:%d: require(%q): %s is not compiled",
                util.join(game_dir, rel), dep.line, dep.name, resolved)
            end
          end
        end
      else
        resolved = util.join(game_dir, dep.name)
        if not util.exists(resolved) then
          resolved = nil
        else
          resolved = util.relative(game_dir, resolved)
        end
      end
      if not resolved then
        errors[#errors + 1] = string.format("%s:%d: %s(%q): not found",
          util.join(game_dir, rel), dep.line,
          dep.kind == "require" and "require" or "love.filesystem.load", dep.name)
      elseif resolved ~= "external" then
        edges[#edges + 1] = { from = rel, to = resolved }
      end
    end
  end
  if #errors > 0 then fail("love: unresolved dependencies:\n  %s", table.concat(errors, "\n  ")) end
  return { modules = modules, edges = edges }
end

--- Validate a LÖVE Native project and return its plan.
-- opts: { game = dir, engine = dir, sdk = dir, build_dir = dir }
function M.plan(opts)
  opts = opts or {}
  local game = M.discover(opts.game)
  local manifest = M.load_manifest(game.dir)
  local engine = util.absolute(M.engine_source(opts.engine
    or (manifest and manifest.engine and manifest.engine.source), manifest))
  local sdk = util.absolute(M.sdk_root(opts.sdk or os.getenv("LUANC_INTEROP_DIR")))
  local build_dir = util.absolute(opts.build_dir or util.join(game.dir, "build/love"))
  local graph = M.module_graph(game.dir, manifest, { engine, build_dir })
  local sdk_info = M.sdk_info(sdk)
  local platform = opts.platform and normalize_os(opts.platform) or nil
  return {
    framework = "love",
    experimental = true,
    platform = platform,
    game = game,
    manifest = manifest,
    engine = engine,
    sdk = sdk,
    sdk_info = sdk_info,
    build_dir = build_dir,
    modules = graph.modules,
    edges = graph.edges,
    targets = M.TARGETS,
    aot = util.join(sdk, "tools/love_aot.lua"),
    tools = M.toolchain(sdk),
    abi = sdk_info.dynabi,
    runtime_abi = sdk_info.runtime_abi,
    runtime_signature = sdk_info.runtime_signature,
    host = { os = M.host_os(), arch = M.host_arch() },
  }
end

----------------------------------------------------------------- check --

local MANIFEST_FIELDS = {
  format = true, version = true, name = true, entry = true, modules = true,
  assets = true, engine = true, runtime = true, native = true, target = true,
  optimize = true, identity = true, android = true,
}
local ENGINE_FIELDS = { love = true, love_commit = true, snippets = true }
local RUNTIME_FIELDS = { mode = true }
local TARGET_FIELDS = { os = true, arch = true }
local ANDROID_FIELDS = {
  application_id = true, name = true, version_code = true, version_name = true,
  min_sdk = true, target_sdk = true, compile_sdk = true, orientation = true,
  icon = true, permissions = true,
}
local ANDROID_ORIENTATIONS = {
  landscape = true, portrait = true, sensor = true, fullSensor = true,
  sensorLandscape = true, sensorPortrait = true, unspecified = true,
  fullUser = true, user = true, userLandscape = true, userPortrait = true,
  reverseLandscape = true, reversePortrait = true, locked = true, nosensor = true,
}

local function check_relpath(path, what, errors)
  if type(path) ~= "string" or path == "" then
    errors[#errors + 1] = what .. " must be a non-empty string"; return false
  end
  if path:sub(1, 1) == "/" or path:match("^%a:[/\\]") then
    errors[#errors + 1] = string.format("%s must be relative to the project root, got %q", what, path)
    return false
  end
  for part in path:gmatch("[^/]+") do
    if part == ".." or part == "." then
      errors[#errors + 1] = string.format("%s must not contain %q: %q", what, part, path)
      return false
    end
  end
  if path:find("\\", 1, true) then
    errors[#errors + 1] = string.format("%s must use '/' separators: %q", what, path)
    return false
  end
  if path:find("//", 1, true) or path:sub(-1) == "/" then
    errors[#errors + 1] = string.format("%s has an empty component: %q", what, path)
    return false
  end
  return true
end

local function check_fields(t, allowed, what, errors)
  if type(t) ~= "table" then errors[#errors + 1] = what .. " must be a table"; return end
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do
    if not allowed[k] then
      errors[#errors + 1] = string.format("%s: unknown field %q", what, k)
    end
  end
end

local function love_tree_version(love)
  local h = util.read_file(util.join(love, "src/common/version.h")) or ""
  return h:match('LOVE_VERSION_STRING%s+"([^"]+)"')
end

local function is_integer(v)
  return type(v) == "number" and v == math.floor(v)
end

--- Validate and normalize love.project.lua's optional `android` block.
-- Returns { application_id, name, version_code, version_name, min_sdk,
-- target_sdk, compile_sdk, orientation, icon (absolute path or nil),
-- permissions = { ... } }.  Diagnostics go into `errors`.
function M.android_config(manifest, game_dir, errors)
  local cfg = {
    name = manifest and manifest.name or "game",
    version_code = 1, version_name = "1.0", min_sdk = 21, target_sdk = 34,
    compile_sdk = 34, orientation = "landscape", permissions = {},
  }
  if not manifest or manifest.android == nil then return cfg end
  local a = manifest.android
  if type(a) ~= "table" then
    errors[#errors + 1] = "manifest android must be a table"
    return cfg
  end
  check_fields(a, ANDROID_FIELDS, "android", errors)
  if type(a.application_id) ~= "string"
    or not a.application_id:match("^[a-z][a-z0-9_]*%.[a-z][a-z0-9_.]*$") then
    errors[#errors + 1] = "android.application_id must be a reverse-DNS id such as "
      .. "\"org.example.game\" (lowercase segments)"
  else
    cfg.application_id = a.application_id
  end
  if a.name ~= nil then
    if type(a.name) ~= "string" or a.name == "" then
      errors[#errors + 1] = "android.name must be a non-empty string"
    else cfg.name = a.name end
  end
  for _, field in ipairs({ "version_code", "min_sdk", "target_sdk", "compile_sdk" }) do
    if a[field] ~= nil then
      if not is_integer(a[field]) or a[field] <= 0 then
        errors[#errors + 1] = string.format("android.%s must be a positive integer", field)
      else cfg[field] = a[field] end
    end
  end
  if a.version_name ~= nil then
    if type(a.version_name) ~= "string" or a.version_name == "" then
      errors[#errors + 1] = "android.version_name must be a non-empty string"
    else cfg.version_name = a.version_name end
  end
  if cfg.min_sdk < 21 then
    errors[#errors + 1] = string.format("android.min_sdk must be >= 21 (got %s)", tostring(cfg.min_sdk))
  end
  if cfg.target_sdk < cfg.min_sdk then
    errors[#errors + 1] = string.format("android.target_sdk (%s) must be >= android.min_sdk (%s)",
      tostring(cfg.target_sdk), tostring(cfg.min_sdk))
  end
  if cfg.compile_sdk < cfg.target_sdk then
    errors[#errors + 1] = string.format("android.compile_sdk (%s) must be >= android.target_sdk (%s)",
      tostring(cfg.compile_sdk), tostring(cfg.target_sdk))
  end
  if a.orientation ~= nil then
    if type(a.orientation) ~= "string" or not ANDROID_ORIENTATIONS[a.orientation] then
      errors[#errors + 1] = "android.orientation must be one of the Android screenOrientation values"
    else cfg.orientation = a.orientation end
  end
  if a.icon ~= nil then
    if check_relpath(a.icon, "android.icon", errors) then
      local p = util.join(game_dir, a.icon)
      if not util.exists(p) then
        errors[#errors + 1] = string.format("android.icon not found: %s", a.icon)
      elseif not a.icon:lower():match("%.png$") then
        errors[#errors + 1] = "android.icon must be a PNG file: " .. a.icon
      else cfg.icon = p end
    end
  end
  if a.permissions ~= nil then
    if type(a.permissions) ~= "table" then
      errors[#errors + 1] = "android.permissions must be a list of Android permission names"
    else
      local seen = {}
      for i, perm in ipairs(a.permissions) do
        if type(perm) ~= "string" or not perm:match("^[%w_]+[%w_%.]*%.[%w_]+$") then
          errors[#errors + 1] = string.format("android.permissions[%d] must be a permission name", i)
        elseif seen[perm] then
          errors[#errors + 1] = "android.permissions repeats " .. perm
        else seen[perm] = true; cfg.permissions[#cfg.permissions + 1] = perm end
      end
    end
  end
  return cfg
end

--- Host-side Android toolchain discovery for diagnostics (the build script
-- script re-discovers the same paths and fails with the same reasons).
function M.android_toolchain(compile_sdk)
  local info = { problems = {} }
  local function add_problem(fmt, ...)
    info.problems[#info.problems + 1] = string.format(fmt, ...)
  end
  local home = os.getenv("HOME") or ""
  local sdk
  local sdk_candidates = {
    os.getenv("ANDROID_SDK_ROOT"), os.getenv("ANDROID_HOME"),
    "/usr/local/lib/android/sdk", util.join(home, "Android/Sdk"),
    util.join(home, "opt/android-sdk"),
  }
  for _, cand in ipairs(sdk_candidates) do
    if cand and cand ~= "" and util.is_dir(util.join(cand, "platforms"))
      and util.is_dir(util.join(cand, "build-tools")) then
      sdk = cand; break
    end
  end
  if not sdk then
    add_problem("Android SDK not found (set ANDROID_SDK_ROOT/ANDROID_HOME; need platforms/ and build-tools/)")
  else
    info.sdk = util.absolute(sdk)
    local csdk = tonumber(compile_sdk) or 34
    if not util.exists(util.join(info.sdk, "platforms/android-" .. csdk .. "/android.jar")) then
      add_problem("Android platform %d not installed under %s/platforms (sdkmanager \"platforms;android-%d\")",
        csdk, info.sdk, csdk)
    end
    local newest, newest_name = nil, nil
    local preferred = os.getenv("LUANC_ANDROID_BUILD_TOOLS") or "34.0.0"
    if util.exists(util.join(info.sdk, "build-tools", preferred, "apksigner")) then
      newest_name = preferred
    else
      local handle = io.popen("ls -1 " .. util.shell_quote(util.join(info.sdk, "build-tools"))
        .. " 2>/dev/null | sort -V | tail -1")
      if handle then
        newest_name = util.trim(handle:read("*a") or ""); handle:close()
      end
    end
    if newest_name and newest_name ~= "" then
      newest = util.join(info.sdk, "build-tools/" .. newest_name)
      if util.exists(util.join(newest, "apksigner")) then
        info.build_tools = newest_name
      end
    end
    if not info.build_tools then
      add_problem("Android build-tools (apksigner/zipalign) not found under %s/build-tools", info.sdk)
    end
  end
  local ndk
  local ndk_candidates = { os.getenv("ANDROID_NDK_HOME"), os.getenv("ANDROID_NDK_ROOT") }
  if info.sdk then
    ndk_candidates[#ndk_candidates + 1] = util.join(info.sdk, "ndk/25.2.9519653")
    ndk_candidates[#ndk_candidates + 1] = util.join(info.sdk, "ndk")
  end
  for _, cand in ipairs(ndk_candidates) do
    if cand and util.is_dir(util.join(cand, "toolchains")) then
      ndk = cand; break
    elseif cand and util.is_dir(cand) then
      local h = io.popen("ls -1 " .. util.shell_quote(cand) .. "/*/toolchains 2>/dev/null | head -1")
      if h then
        local found = util.trim(h:read("*a") or ""); h:close()
        if found ~= "" then ndk = found:gsub("/toolchains$", ""); break end
      end
    end
  end
  if not ndk then
    add_problem("Android NDK not found (install NDK 25.2.9519653 or set ANDROID_NDK_HOME)")
  else
    info.ndk = util.absolute(ndk)
    local props = util.read_file(util.join(info.ndk, "source.properties")) or ""
    info.ndk_version = util.trim(props:match("Pkg%.Revision%s*=%s*([^\r\n]+)") or "")
    if info.ndk_version == "" then info.ndk_version = "unknown" end
  end
  local java_ok, java_out = pcall(util.exec_capture, "java -version 2>&1")
  if not java_ok or not java_out or not java_out:match('"17%.') then
    local first = java_ok and java_out and util.trim(java_out:match("[^\n]+") or "") or "java not found"
    add_problem("JDK 17 is required by Gradle 8.1/Android Gradle Plugin 8.1.1 (%s)", first)
  end
  for _, tool in ipairs({ "patch", "unzip" }) do
    if not util.exec("command -v " .. tool .. " >/dev/null 2>&1") then
      add_problem("host tool '%s' not found (needed by the Android build)", tool)
    end
  end
  if not util.exec("command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1") then
    add_problem("curl or wget not found (needed to fetch the pinned love-android tarball)")
  end
  return info
end

--- Validate the project, its environment and the ABI contract.  Raises one
-- error listing every diagnostic; returns the plan on success.
function M.check(plan, opts)
  opts = opts or {}
  local errors = {}
  local function add(fmt, ...) errors[#errors + 1] = string.format(fmt, ...) end
  local game_dir = plan.game.dir
  local m = plan.manifest
  local platform = plan.platform or plan.host.os
  if plan.platform and plan.platform ~= "android" and plan.platform ~= plan.host.os then
    add("unsupported --platform %q (supported: %s, android)", tostring(plan.platform), plan.host.os)
  end
  local is_android = platform == "android"
  if m then
    check_fields(m, MANIFEST_FIELDS, "manifest", errors)
    if m.entry ~= "main.lua" then
      add("manifest entry must be \"main.lua\" (LÖVE boots the module 'main'), got %q",
        tostring(m.entry))
    end
    if not util.exists(util.join(game_dir, "main.lua")) then
      add("entry main.lua not found in %s", game_dir)
    end
    if m.modules ~= nil then
      if type(m.modules) ~= "table" then
        add("manifest modules must be a list of Lua files")
      else
        for _, rel in ipairs(m.modules) do
          if check_relpath(rel, "module", errors) then
            if not rel:match("%.lua$") then
              add("module %q is not a .lua file", rel)
            elseif not util.exists(util.join(game_dir, rel)) then
              add("manifest module %s not found", rel)
            end
          end
        end
      end
    end
    if m.assets ~= nil then
      if type(m.assets) ~= "table" then
        add("manifest assets must be a list of files")
      else
        for _, asset in ipairs(m.assets) do
          if check_relpath(asset, "asset", errors) then
            if asset:match("%.lua$") then
              add("asset %q is Lua source; game code is compiled, never packaged as data", asset)
            elseif not util.exists(util.join(game_dir, asset)) then
              add("manifest asset %s not found", asset)
            end
          end
        end
      end
    end
    check_fields(m.engine or {}, ENGINE_FIELDS, "engine", errors)
    if type((m.engine or {}).love) ~= "string" then
      add("manifest engine.love must be the LÖVE version string, e.g. \"11.5\"")
    end
    check_fields(m.runtime or {}, RUNTIME_FIELDS, "runtime", errors)
    local mode = (m.runtime or {}).mode or "strict"
    if mode ~= "strict" then
      add("runtime.mode must be \"strict\" for LÖVE Native, got %q", tostring(mode))
    end
    check_fields(m.target or {}, TARGET_FIELDS, "target", errors)
    local target = m.target or {}
    if is_android then
      if target.os and normalize_os(target.os) ~= "android" then
        add("target os %q differs from --platform android; a LÖVE Native project targets one platform at a time (set target.os = \"android\" or remove it)",
          tostring(target.os))
      end
      if target.arch and normalize_arch(target.arch) ~= "arm64"
        and normalize_arch(target.arch) ~= "x86_64" then
        add("target arch %q is not an Android ABI architecture (arm64 or x86_64)", tostring(target.arch))
      end
      if opts.abi and target.arch then
        local wanted = M.android_abi_list(opts.abi)
        if wanted and #wanted == 1 then
          local ta = normalize_arch(target.arch)
          local want_arch = M.ANDROID_ARCH[wanted[1]]
          if ta ~= want_arch then
            add("manifest target.arch %q does not match --abi %q (target architecture %s)",
              tostring(target.arch), wanted[1], tostring(want_arch))
          end
        end
      end
      plan.android_config = M.android_config(m, game_dir, errors)
      if not plan.android_config.application_id and (m.android == nil or type(m.android) == "table"
        and m.android.application_id == nil) then
        add("android.application_id is required for --platform android (set manifest android = { application_id = \"org.example.game\", ... })")
      end
    else
      if target.os and normalize_os(target.os) ~= plan.host.os then
        add("target os %q differs from host os %q; LuaMake builds the authentic engine natively (no cross-engine target)",
          tostring(target.os), plan.host.os)
      end
      if target.arch and normalize_arch(target.arch) ~= plan.host.arch then
        add("target arch %q differs from host arch %q; LuaMake builds the authentic engine natively (no cross-engine target)",
          tostring(target.arch), plan.host.arch)
      end
    end
    if m.optimize ~= nil and (type(m.optimize) ~= "number" or m.optimize < 0 or m.optimize > 3) then
      add("optimize must be a number 0..3")
    end
  elseif is_android then
    plan.android_config = M.android_config(nil, game_dir, errors)
    add("android.application_id is required for --platform android")
  end

  -- Engine validity and patch state.
  local love_cpp = util.join(plan.engine, "src/love.cpp")
  if not util.exists(love_cpp) then
    add("engine source not found at %s (missing src/love.cpp)", plan.engine)
  end
  local cmake = util.read_file(util.join(plan.engine, "CMakeLists.txt")) or ""
  if not cmake:match("LUANC_SDK_DIR") then
    add("engine source at %s does not carry the LuaNC patch set (LUANC_SDK_DIR missing); apply compiler/interop/love/patches/0001-luanc-native.patch",
      plan.engine)
  end
  if is_android then
    if not util.exists(util.join(plan.engine, "Android.mk")) then
      add("engine source at %s has no Android.mk (not a LÖVE 11.5 source tree)", plan.engine)
    end
    if not util.exists(util.join(plan.engine, "src/common/android.cpp")) then
      add("engine source at %s has no src/common/android.cpp", plan.engine)
    end
  end
  local tree_version = love_tree_version(plan.engine)
  if not tree_version then
    add("engine source at %s is not a LÖVE source tree (missing src/common/version.h)", plan.engine)
  elseif m and m.engine and m.engine.love and m.engine.love ~= tree_version then
    add("manifest declares LÖVE %s but the engine tree is %s", tostring(m.engine.love), tree_version)
  end

  -- SDK availability: all published tools and the runtime/compiler pieces.
  local missing = {}
  for _, tool in ipairs(plan.tools or {}) do
    if not tool.found then missing[#missing + 1] = tool.name .. " (" .. tool.path .. ")" end
  end
  if #missing > 0 then
    add("LuaNC Native SDK at %s is incomplete; missing: %s", plan.sdk, table.concat(missing, ", "))
  end
  if is_android then
    local missing_android = {}
    for _, rel in ipairs(M.ANDROID_TOOLS) do
      if not util.exists(util.join(plan.sdk, rel)) then
        missing_android[#missing_android + 1] = rel
      end
    end
    if #missing_android > 0 then
      add("LuaNC Native SDK at %s lacks the LOVE Android tools: %s (use an SDK tree/prefix that includes compiler/interop/love/android)",
        plan.sdk, table.concat(missing_android, ", "))
    end
  end
  local info = plan.sdk_info or {}
  if not util.exists(info.rt_h_path or util.join(plan.sdk, "runtime/luanc_rt.h")) then
    add("LuaNC runtime header not found under SDK %s (expected runtime/luanc_rt.h or ../src/luanc/backend/c/runtime/luanc_rt.h)",
      plan.sdk)
  end
  if not util.exists(util.join(info.include_dir or util.join(plan.sdk, "include"), "luanc/lnc.h")) then
    add("LuaNC Native SDK header luanc/lnc.h not found under %s", info.include_dir or plan.sdk)
  end
  if not util.exists(util.join(info.sdk_src or util.join(plan.sdk, "src"), "lnc_api.c")) then
    add("LuaNC Native SDK source src/lnc_api.c not found under %s", plan.sdk)
  end
  -- Runtime and ABI identity.
  if not info.dynabi then
    add("cannot read the compiler DYNABI from %s", info.emit_path or "<SDK>")
  end
  if not info.runtime_abi then
    add("cannot read the runtime LNC_DYNABI from %s", info.rt_c_path or "<SDK>")
  end
  if info.dynabi and info.runtime_abi and info.dynabi ~= info.runtime_abi then
    add("runtime ABI mismatch inside the SDK: compiler DYNABI %s, runtime LNC_DYNABI %s (rebuild the SDK from one LuaNC tree)",
      info.dynabi, info.runtime_abi)
  end
  if info.dynabi and info.dynabi ~= M.ACCEPTED_ABI then
    add("unsupported LuaNC runtime ABI %s (the accepted product baseline is %s)",
      info.dynabi, M.ACCEPTED_ABI)
  end
  if info.sdk_abi and tonumber(info.sdk_abi) ~= 1 then
    add("unsupported LuaNC Native SDK ABI %s (expected 1)", tostring(info.sdk_abi))
  end

  -- Host toolchain and Lua host availability.  Unit tests (stub SDKs with
  -- no build) may opt out with { require_toolchain = false }; the CLI always
  -- runs the full check.
  if opts.require_toolchain ~= false then
    local ok, host = pcall(M.lua_host)
    if not ok or not host or host == "" then
      add("no Lua host to run the SDK tools (set LUA)")
    end
    if is_android then
      local at = M.android_toolchain(plan.android_config and plan.android_config.compile_sdk or 34)
      plan.android_tools = at
      for _, problem in ipairs(at.problems or {}) do add("%s", problem) end
    else
      local cc = os.getenv("CC")
      local cc_ok = false
      if cc and cc ~= "" then
        cc_ok = tool_exists(cc)
      else
        for _, candidate in ipairs({ "cc", "gcc", "clang" }) do
          if tool_exists(candidate) then cc = candidate; cc_ok = true; break end
        end
      end
      if not cc_ok then
        add("no C compiler found (set CC or install cc/gcc/clang)")
      end
      if not tool_exists("cmake") then
        add("cmake not found (needed to build the authentic LÖVE engine)")
      end
      if plan.host.os == "windows" and not tool_exists("ninja") then
        add("ninja not found (needed by the Windows MinGW engine build)")
      end
      if plan.host.os == "macos" and not tool_exists("brew") then
        add("Homebrew not found (needed for the macOS engine dependencies)")
      end
    end
  end

  if #errors > 0 then
    fail("love: invalid LÖVE Native project (%d diagnostic%s):\n  - %s",
      #errors, #errors == 1 and "" or "s", table.concat(errors, "\n  - "))
  end
  return plan
end

------------------------------------------------------------------ backend --

local function sdk_tool(plan, rel)
  local path = util.join(plan.sdk, rel)
  if not util.exists(path) then
    fail("love: %s not found in the SDK at %s (is it a LuaNC Native SDK?)", rel, plan.sdk)
  end
  return path
end

--- The Lua host that runs the SDK's Lua tools.  A LOVE build needs one
-- (LUAMAKE_LOVE.md: bootstrap/compilation requirement); the artifact does not.
function M.lua_host()
  local env = os.getenv("LUA")
  if env and env ~= "" then return env end
  local host = util.interpreter()
  if not host or host == "" then
    fail("love: no Lua host to run the SDK tools (set LUA)")
  end
  return host
end

--- Compile the AOT registry (engine snippets + game modules) into build_dir.
-- Returns the registry path; also records love_aot.meta next to it.
function M.registry(plan, opts)
  opts = opts or {}
  -- Absolute paths: CMake resolves a relative source file against the engine
  -- tree, and the tools may run with any cwd.
  local out = util.absolute(opts.registry or util.join(plan.build_dir, "love_aot.c"))
  local meta = util.absolute(opts.meta or util.join(plan.build_dir, "love_aot.meta"))
  util.mkdir_p(util.dirname(out))
  -- Generate next to the target and replace it only when the bytes change:
  -- an unchanged registry must not trigger a recompile (incremental build).
  local tmp = out .. ".tmp"
  local meta_tmp = meta .. ".tmp"
  local cmd = {
    M.lua_host(), util.absolute(sdk_tool(plan, "tools/love_aot.lua")),
    "--love", util.absolute(plan.engine), "--out", tmp, "--print-meta",
  }
  if plan.manifest then
    cmd[#cmd + 1] = "--manifest"
    cmd[#cmd + 1] = util.absolute(util.join(plan.game.dir, M.MANIFEST))
  else
    cmd[#cmd + 1] = "--game"
    cmd[#cmd + 1] = util.absolute(plan.game.dir)
  end
  local target_os = opts.target_os or (plan.platform == "android" and "android" or nil)
  if target_os then
    local target_arch = opts.arch
    if not target_arch or target_arch == "" then
      target_arch = plan.manifest and plan.manifest.target
        and normalize_arch(plan.manifest.target.arch or "") or ""
    end
    if target_os == "android" then
      if target_arch ~= "arm64" and target_arch ~= "x86_64" then
        local abis = M.android_abi_list(opts.abi or "arm64-v8a")
        target_arch = abis and M.ANDROID_ARCH[abis[1]] or "arm64"
      end
    end
    cmd[#cmd + 1] = "--target-os"
    cmd[#cmd + 1] = target_os
    if target_arch ~= "" then
      cmd[#cmd + 1] = "--target-arch"
      cmd[#cmd + 1] = target_arch
    end
  end
  for i, part in ipairs(cmd) do cmd[i] = util.shell_quote(part) end
  -- An installed SDK keeps the runtime at <sdk>/runtime; the compiler
  -- library finds it there only when told (the documented prefix contract).
  local env = ""
  local runtime = util.absolute(util.join(plan.sdk, "runtime"))
  local runtime_env = os.getenv("LUANC_RUNTIME_DIR")
  if (not runtime_env or runtime_env == "") and util.exists(util.join(runtime, "luanc_rt.h")) then
    env = "LUANC_RUNTIME_DIR=" .. util.shell_quote(runtime) .. " "
  end
  local logfile = util.absolute(util.join(plan.build_dir, "registry.log"))
  if not util.exec(env .. table.concat(cmd, " ") .. " > " .. util.shell_quote(meta_tmp)
      .. " 2> " .. util.shell_quote(logfile)) then
    local log = util.read_file(logfile) or ""
    os.remove(tmp)
    os.remove(meta_tmp)
    fail("love: the AOT registry could not be generated from %s\n  %s",
      plan.game.dir, util.trim(log):sub(1, 2000))
  end
  local generated = util.read_file(tmp) or ""
  if generated == "" then
    os.remove(tmp); os.remove(meta_tmp)
    fail("love: the SDK's love_aot.lua produced no registry for %s", plan.game.dir)
  end
  if generated ~= (util.read_file(out) or "") then
    util.write_file(out, generated)
  end
  os.remove(tmp)
  local meta_text = util.read_file(meta_tmp) or ""
  if meta_text ~= (util.read_file(meta) or "") then
    util.write_file(meta, meta_text)
  end
  os.remove(meta_tmp)
  return out, meta
end

--- Directories holding shared libraries of the build, for the runtime
-- library search path (the build has no RPATH on purpose: a distribution
-- must not point back).  Covers ELF (.so), Mach-O (.dylib) and PE (.dll).
function M.library_path(build_dir)
  local dirs, seen = {}, {}
  for _, file in ipairs(util.list_files(build_dir)) do
    -- The packaged copies come from a previous package run, not the build.
    if not file:match("/package/") and not file:match("/licenses/")
      and not file:match("/gamedata/") and not file:match("/dist/")
      and not file:match("/driver/")
      and (file:match("%.so$") or file:match("%.so%.") or file:match("%.dylib$")
        or file:match("%.dll$") or file:match("%.[Ee][Xx][Ee]$")) then
      local dir = util.absolute(util.dirname(file))
      if not seen[dir] then seen[dir] = true; dirs[#dirs + 1] = dir end
    end
  end
  table.sort(dirs)
  return table.concat(dirs, ":")
end

-- Prefix a command with the dynamic library path variable of the host.
local function library_env(libpath)
  if not libpath or libpath == "" then return "" end
  local host = M.host_os()
  local name = host == "macos" and "DYLD_LIBRARY_PATH"
    or (host == "windows" and "PATH" or "LD_LIBRARY_PATH")
  return name .. "=" .. util.shell_quote(libpath .. ":") .. '"$' .. name .. '" '
end
M.library_env = library_env

--- Build the engine and the game: registry, then the authentic engine.
-- Returns { executable, registry, meta, build_dir, log }.
function M.build(plan, opts)
  opts = opts or {}
  if plan.platform == "android" then return M.build_android(plan, opts) end
  M.check(plan, opts)
  local build_dir = util.absolute(plan.build_dir)
  util.mkdir_p(build_dir)
  local registry, meta = M.registry(plan, {
    registry = opts.registry and util.absolute(opts.registry)
      or util.join(build_dir, "love_aot.c"),
  })
  local script = util.absolute(sdk_tool(plan, "love/love_native_build.sh"))
  local log = util.join(build_dir, "build.log")
  local jobs = tostring(opts.jobs or 4)
  local cmd = table.concat({
    "bash", util.shell_quote(script), util.shell_quote(util.absolute(plan.engine)),
    util.shell_quote(build_dir), util.shell_quote(registry),
    util.shell_quote(util.absolute(plan.sdk)), jobs,
  }, " ")
  -- Keep the exit status: the output is redirected to a log, not piped
  -- through a last command that would report its own status.
  local ok = util.exec(cmd .. " > " .. util.shell_quote(log) .. " 2>&1")
  local text = util.read_file(log) or ""
  if not ok then
    local tail = {}
    for line in text:gmatch("[^\n]+") do
      tail[#tail + 1] = line
      if #tail > 20 then table.remove(tail, 1) end
    end
    fail("love: the engine build failed (log: %s)\n  %s", log, table.concat(tail, "\n  "))
  end
  local exe = text:match("executable: ([^\n]+)%s*$") or text:match("executable: ([^\n]+)")
  if not exe or exe == "" then fail("love: the build log has no executable line (%s)", log) end
  exe = util.absolute(util.trim(exe))
  if not util.exists(exe) then
    fail("love: the build reported executable %s, but that file does not exist (%s)", exe, log)
  end
  return { executable = exe, registry = registry, meta = meta,
    build_dir = build_dir, log = log }
end

local function tail_lines(text, count)
  local tail = {}
  for line in tostring(text or ""):gmatch("[^\n]+") do
    tail[#tail + 1] = line
    if #tail > (count or 30) then table.remove(tail, 1) end
  end
  return table.concat(tail, "\n  ")
end

--- Build one or more Android APKs through the SDK Android tools.  The AOT
-- registry is generated per ABI (target android-<arch>), the authentic
-- love-android 11.5 project builds liblove.so with the LuaNC runtime/SDK and
-- that registry, and the APK is audited before returning.
function M.build_android(plan, opts)
  opts = opts or {}
  M.check(plan, opts)
  local cfg = plan.android_config
  local build_dir = util.absolute(plan.build_dir)
  util.mkdir_p(build_dir)
  local spec = opts.abi
  if not spec or spec == "" then
    local ta = plan.manifest and plan.manifest.target and plan.manifest.target.arch
    if ta then
      local na = normalize_arch(ta)
      spec = na == "arm64" and "arm64-v8a" or (na == "x86_64" and "x86_64" or nil)
    end
  end
  local abis = M.android_abi_list(spec or "arm64-v8a")
  if not abis then
    fail("love: unsupported Android ABI %q (supported: arm64-v8a, x86_64, all)", tostring(spec))
  end
  local mode = opts.mode or (opts.config and opts.config.mode) or "debug"
  if mode ~= "debug" and mode ~= "release" then
    fail("love: invalid Android build mode %q (use debug or release)", tostring(mode))
  end
  local script = util.absolute(sdk_tool(plan, "love/android/love_android_build.sh"))
  local assets_dir, asset_count = M.stage_assets(plan, {
    dest = util.join(build_dir, "android", "gamedata"),
  })
  local tools = plan.android_tools or {}
  local apks = {}
  for _, abi in ipairs(abis) do
    local arch = M.ANDROID_ARCH[abi]
    local adir = util.join(build_dir, "android", abi)
    util.mkdir_p(adir)
    local registry, meta = M.registry(plan, {
      registry = util.join(adir, "love_aot.c"),
      meta = util.join(adir, "love_aot.meta"),
      arch = arch,
    })
    local log = util.join(adir, "build.log")
    local args = {
      "bash", util.shell_quote(script),
      util.shell_quote(util.absolute(plan.engine)),
      util.shell_quote(util.absolute(plan.build_dir)),
      util.shell_quote(registry), util.shell_quote(util.absolute(plan.sdk)), abi,
      "--game", util.shell_quote(util.absolute(plan.game.dir)),
      "--assets-dir", util.shell_quote(assets_dir),
      "--project-name", util.shell_quote(plan.manifest and plan.manifest.name or "game"),
      "--app-name", util.shell_quote(cfg.name or "game"),
      "--application-id", util.shell_quote(cfg.application_id),
      "--version-code", tostring(cfg.version_code or 1),
      "--version-name", util.shell_quote(cfg.version_name or "1.0"),
      "--min-sdk", tostring(cfg.min_sdk or 21),
      "--target-sdk", tostring(cfg.target_sdk or 34),
      "--compile-sdk", tostring(cfg.compile_sdk or 34),
      "--orientation", util.shell_quote(cfg.orientation or "landscape"),
      "--mode", mode,
    }
    if cfg.icon then
      args[#args + 1] = "--icon"; args[#args + 1] = util.shell_quote(cfg.icon)
    end
    for _, perm in ipairs(cfg.permissions or {}) do
      args[#args + 1] = "--permission"; args[#args + 1] = util.shell_quote(perm)
    end
    if tools.sdk then
      args[#args + 1] = "--android-sdk"; args[#args + 1] = util.shell_quote(tools.sdk)
    end
    if tools.ndk then
      args[#args + 1] = "--ndk"; args[#args + 1] = util.shell_quote(tools.ndk)
    end
    if tools.build_tools then
      args[#args + 1] = "--build-tools"; args[#args + 1] = util.shell_quote(tools.build_tools)
    end
    if opts.jobs and tonumber(opts.jobs) and tonumber(opts.jobs) > 0 then
      args[#args + 1] = "--jobs"; args[#args + 1] = tostring(opts.jobs)
    end
    local cmd = table.concat(args, " ")
    local ok = util.exec(cmd .. " > " .. util.shell_quote(log) .. " 2>&1")
    local text = util.read_file(log) or ""
    if not ok then
      fail("love: Android build failed for %s (log: %s)\n  %s", abi, log, tail_lines(text, 40))
    end
    local apk = text:match("apk: ([^\n]+)")
    local metapath = text:match("metadata: ([^\n]+)")
    local sha = text:match("sha256: ([0-9a-f]+)")
    if not apk or not util.exists(apk) then
      fail("love: the Android build produced no APK for %s (log: %s)", abi, log)
    end
    apks[#apks + 1] = {
      abi = abi, arch = arch, apk = util.absolute(apk),
      metadata = metapath and util.absolute(metapath) or nil,
      sha256 = sha, registry = registry, meta = meta,
      build_dir = adir, log = log, assets = asset_count,
    }
  end
  local artifact = {
    platform = "android", mode = mode, abis = abis, apks = apks,
    apk = apks[1].apk, metadata = apks[1].metadata,
    registry = apks[1].registry, meta = apks[1].meta,
    build_dir = util.join(build_dir, "android"), log = apks[1].log,
  }
  return artifact
end

--- The asset-only game directory the executable reads through
-- love.filesystem: every file of the game tree except Lua sources (the game
-- code is native) and everything under excluded roots.  Returns its path
-- and the number of files.
function M.stage_assets(plan, opts)
  opts = opts or {}
  local dest = util.absolute(opts.dest or util.join(plan.build_dir, "gamedata"))
  util.remove_all(dest, util.absolute(plan.build_dir))
  util.mkdir_p(dest)
  local game = util.absolute(plan.game.dir)
  local prefix = game .. "/"
  local exclude = { plan.engine, plan.build_dir, util.join(game, ".git"),
    util.join(game, ".luamake") }
  local n = 0
  for _, file in ipairs(util.list_files(game)) do
    local abs = util.absolute(file)
    local rel = abs:sub(1, #prefix) == prefix and abs:sub(#prefix + 1) or nil
    if rel and not under_any(abs, exclude)
      and not rel:match("%.lua$") and rel ~= M.MANIFEST then
      util.write_file(util.join(dest, rel), util.read_file(abs) or "")
      n = n + 1
    end
  end
  return dest, n
end

-- A tiny deterministic JSON writer for the package dependency manifest.
local function json_escape(s)
  return (tostring(s):gsub("\\", "\\\\"):gsub('"', '\\"')
    :gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t"))
end

local function write_package_manifest(out, plan, artifact)
  local identity = ""
  local meta = util.read_file(artifact.meta or "") or ""
  identity = meta:match("^([^\n]+)") or ""
  local files = {}
  local sha256 = require("luamake.sha256")
  for _, path in ipairs(util.list_files(out)) do
    local rel = util.relative(out, path)
    if rel ~= "love-native.json" then
      local data = util.read_file(path) or ""
      local sha = sha256.sha256_file(path) or ""
      files[#files + 1] = { path = rel, bytes = #data, sha256 = sha }
    end
  end
  local lines = { "{",
    '  "format": "luanc-love-native",', '  "version": 1,',
    string.format('  "target": { "os": "%s", "arch": "%s" },',
      plan.host.os, plan.host.arch),
    string.format('  "aot_identity": "%s",', json_escape(identity)),
    string.format('  "runtime_abi": "%s",', json_escape(plan.abi or "")),
    string.format('  "runtime_signature": "%s",', json_escape(plan.runtime_signature or "")),
    '  "files": [',
  }
  for i, f in ipairs(files) do
    lines[#lines + 1] = string.format('    { "path": "%s", "bytes": %d, "sha256": "%s" }%s',
      json_escape(f.path), f.bytes, f.sha256, i < #files and "," or "")
  end
  lines[#lines + 1] = "  ]"
  lines[#lines + 1] = "}"
  util.write_file(util.join(out, "love-native.json"), table.concat(lines, "\n") .. "\n")
end

--- Package the built game: executable, engine library, assets and licenses.
-- Returns the package directory.
function M.package(plan, artifact, opts)
  opts = opts or {}
  if plan.platform == "android" then return M.package_android(plan, artifact, opts) end
  M.check(plan, opts)
  local out = util.absolute(opts.out or util.join(plan.build_dir, "package"))
  local data = M.stage_assets(plan)
  -- Licenses: the engine's own text and the SDK's notices, when present.
  local licenses = util.absolute(util.join(plan.build_dir, "licenses"))
  util.remove_all(licenses, util.absolute(plan.build_dir))
  util.mkdir_p(licenses)
  local info = plan.sdk_info or {}
  local docdir = util.absolute(info.doc or util.join(plan.sdk, "doc"))
  for _, src in ipairs({
    util.absolute(util.join(plan.engine, "license.txt")),
    util.join(docdir, "LICENSES.md"),
    util.absolute(util.join(plan.sdk, "VERSION")),
  }) do
    if util.exists(src) then
      util.write_file(util.join(licenses, util.basename(src)), util.read_file(src) or "")
    end
  end
  local libpath = M.library_path(plan.build_dir)
  local env = library_env(libpath)
  local host = plan.host.os
  local ok
  local exe_abs = util.absolute(artifact.executable)
  local build_abs = util.absolute(plan.build_dir)
  if host == "windows" then
    local script = util.absolute(sdk_tool(plan, "love/package_love_native_windows.sh"))
    local meta = util.absolute(artifact.meta or util.join(plan.build_dir, "love_aot.meta"))
    local cmd = table.concat({
      "bash", util.shell_quote(script), util.shell_quote(exe_abs),
      util.shell_quote(build_abs), util.shell_quote(data),
      util.shell_quote(out), util.shell_quote(meta),
      util.shell_quote(util.absolute(plan.engine)),
    }, " ")
    local meta_env = "LUANC_PACKAGE_RUNTIME_ABI=" .. util.shell_quote(tostring(plan.abi or ""))
      .. " LUANC_PACKAGE_RUNTIME_SIGNATURE="
      .. util.shell_quote(tostring(plan.runtime_signature or "")) .. " "
    ok = util.exec(meta_env .. env .. cmd)
  elseif host == "macos" then
    local script = util.absolute(util.join(plan.sdk, "love/package_love_native_macos.sh"))
    if not util.exists(script) then
      fail("love: macOS packaging script not found at %s", script)
    end
    local cmd = table.concat({
      "bash", util.shell_quote(script), util.shell_quote(exe_abs),
      util.shell_quote(data), util.shell_quote(out), util.shell_quote(licenses),
      util.shell_quote(libpath),
    }, " ")
    ok = util.exec(env .. cmd)
  else
    local script = util.absolute(sdk_tool(plan, "love/package_love_native.sh"))
    local cmd = table.concat({
      "bash", util.shell_quote(script), "portable",
      util.shell_quote(exe_abs), util.shell_quote(data),
      util.shell_quote(out), util.shell_quote(licenses),
    }, " ")
    ok = util.exec(env .. cmd)
  end
  if not ok then fail("love: packaging failed (%s)", out) end
  local manifest_path = util.join(out, "love-native.json")
  if not util.exists(manifest_path) then
    write_package_manifest(out, plan, artifact)
  end
  return out
end

--- Package the built Android APK(s): APK + metadata + license notices.
function M.package_android(plan, artifact, opts)
  opts = opts or {}
  M.check(plan, opts)
  local out_root = util.absolute(opts.out or util.join(plan.build_dir, "package"))
  local script = util.absolute(sdk_tool(plan, "love/android/love_android_package.sh"))
  local packages = {}
  local list = artifact.apks or {}
  if #list == 0 then fail("love: no built Android APK to package") end
  for _, entry in ipairs(list) do
    local outdir = #list == 1 and out_root or util.join(out_root, entry.abi)
    local log = util.join(entry.build_dir or plan.build_dir, "package.log")
    util.mkdir_p(util.dirname(log))
    local cmd = table.concat({
      "bash", util.shell_quote(script), util.shell_quote(entry.apk),
      util.shell_quote(entry.metadata or ""), util.shell_quote(outdir),
      util.shell_quote(util.absolute(plan.engine)), util.shell_quote(util.absolute(plan.sdk)),
    }, " ")
    if not util.exec(cmd .. " > " .. util.shell_quote(log) .. " 2>&1") then
      fail("love: Android packaging failed for %s (log: %s)\n  %s",
        entry.abi, log, tail_lines(util.read_file(log) or "", 30))
    end
    packages[#packages + 1] = outdir
  end
  return out_root
end

--- Run an Android APK through adb (install, start, log output).
function M.run_android(plan, artifact, opts)
  opts = opts or {}
  M.check(plan, opts)
  local list = artifact.apks or {}
  if #list == 0 then fail("love: no built Android APK to run") end
  local entry = list[1]
  if #list > 1 then
    local wanted = opts.abi
    if not wanted or wanted == "" then
      fail("love: multiple APKs were built; choose one with --abi arm64-v8a or --abi x86_64")
    end
    local abis = M.android_abi_list(wanted)
    entry = nil
    for _, item in ipairs(list) do
      if abis and #abis == 1 and item.abi == abis[1] then entry = item end
    end
    if not entry then fail("love: no built APK matches --abi %q", tostring(wanted)) end
  end
  local script = util.absolute(sdk_tool(plan, "love/android/love_android_run.sh"))
  local args = {
    "bash", util.shell_quote(script), util.shell_quote(entry.apk),
    "--application-id", util.shell_quote(plan.android_config.application_id),
  }
  if opts.serial and opts.serial ~= "" then
    args[#args + 1] = "--serial"; args[#args + 1] = util.shell_quote(opts.serial)
  end
  if opts.timeout and tonumber(opts.timeout) and tonumber(opts.timeout) > 0 then
    args[#args + 1] = "--timeout"; args[#args + 1] = tostring(opts.timeout)
  end
  if opts.detach then args[#args + 1] = "--detach" end
  local cmd = table.concat(args, " ")
  local ok, code = util.exec(cmd)
  return ok, code
end

--- Run the built game with the staged assets.  Returns success, exit code.
function M.run(plan, artifact, opts)
  opts = opts or {}
  if plan.platform == "android" then return M.run_android(plan, artifact, opts) end
  M.check(plan, opts)
  local data = M.stage_assets(plan)
  local libpath = M.library_path(util.absolute(plan.build_dir))
  local exe_abs = util.absolute(artifact.executable)
  local exe_dir = util.dirname(exe_abs)
  if exe_dir and exe_dir ~= "" and not util.absolute(plan.build_dir):find(exe_dir, 1, true) then
    libpath = exe_dir .. (libpath ~= "" and (":" .. libpath) or "")
  end
  local cmd = table.concat({
    library_env(libpath),
    util.shell_quote(exe_abs),
    util.shell_quote(util.absolute(data)),
  }, " ")
  if opts.args and #opts.args > 0 then
    for _, a in ipairs(opts.args) do
      cmd = cmd .. " " .. util.shell_quote(a)
    end
  end
  local ok, code = util.exec(cmd)
  return ok, code
end

-------------------------------------------------------------------- init --

local INIT_FILES = {
  ["xmake.lua"] = [[
-- LOVE Native project (experimental, opt-in).
-- The LuaNC SDK is found through LUANC_INTEROP_DIR (a source tree or an
-- installed, relocated prefix).
set_framework("love")
love_project {
  game = ".",
  engine = "deps/love",
  build_dir = "build/love",
}
]],
  ["love.project.lua"] = [[
-- The versioned LOVE Native manifest (LUAMAKE_LOVE.md): what is compiled,
-- what is packaged as data, and the engine it is compiled against.
return {
  format = "luanc-love-project",
  version = 1,
  name = "@NAME@",
  entry = "main.lua",
  modules = { "main.lua", "conf.lua" },
  assets = {},
  engine = { love = "11.5", snippets = "auto" },
  runtime = { mode = "strict" },
  optimize = 1,
}
]],
  ["conf.lua"] = [[
function love.conf(t)
  t.identity = "@NAME@"
  t.window.title = "@NAME@"
  t.window.width = 640
  t.window.height = 480
end
]],
  ["main.lua"] = [[
-- A starter that runs unchanged under conventional LOVE and is compiled
-- ahead of time by LuaNC: the shipped game contains no Lua source.
-- LOVE_NATIVE_AUTO_FRAMES=N stops after N rendered frames and writes a state
-- log + framebuffer capture (deterministic CI runs); Escape quits at once.
local AUTO_FRAMES = tonumber(os.getenv("LOVE_NATIVE_AUTO_FRAMES") or "") or 0
local player = { x = 320, y = 240, speed = 220 }
local stars = {}
for i = 1, 60 do
  stars[i] = { x = math.random(640), y = math.random(480), s = math.random() * 2 + 0.5 }
end
local state = { frames = 0, keys = 0 }
local quitting = nil

local function finish(reason)
  local w, h = love.graphics.getDimensions()
  local log = string.format("reason=%s frames=%d keys=%d window=%dx%d\n",
    reason, state.frames, state.keys, w, h)
  love.filesystem.write("run.log", log)
  love.graphics.captureScreenshot("frame.png")
  print("LOVE Native run: " .. log)
  quitting = love.timer.getTime() + 0.5
end

function love.load()
  love.window.setTitle("@NAME@")
  love.graphics.setBackgroundColor(0.04, 0.05, 0.09)
end

function love.update(dt)
  state.frames = state.frames + 1
  local dx, dy = 0, 0
  if love.keyboard.isDown("left", "a") then dx = dx - 1 end
  if love.keyboard.isDown("right", "d") then dx = dx + 1 end
  if love.keyboard.isDown("up", "w") then dy = dy - 1 end
  if love.keyboard.isDown("down", "s") then dy = dy + 1 end
  player.x = math.max(10, math.min(630, player.x + dx * player.speed * dt))
  player.y = math.max(10, math.min(470, player.y + dy * player.speed * dt))
  for _, st in ipairs(stars) do st.y = (st.y + st.s * 12 * dt) % 480 end
  if AUTO_FRAMES > 0 and state.frames >= AUTO_FRAMES and not quitting then
    finish("frames")
  end
  if quitting and love.timer.getTime() >= quitting then love.event.quit() end
end

function love.draw()
  for _, st in ipairs(stars) do
    love.graphics.setColor(1, 1, 1, 0.35 + st.s * 0.2)
    love.graphics.circle("fill", st.x, st.y, st.s)
  end
  love.graphics.setColor(0.35, 0.8, 0.95)
  love.graphics.circle("fill", player.x, player.y, 14)
  love.graphics.setColor(1, 1, 1)
  love.graphics.print("@NAME@ - arrows move, escape quits", 12, 12)
end

function love.keypressed(key)
  state.keys = state.keys + 1
  if key == "escape" then love.event.quit() end
end
]],
  ["README.md"] = [[
# @NAME@ - a LOVE Native starter

`luamake` comes from the TermLib repository; the SDK from `compiler/interop`
or an installed prefix (any location: the prefix is relocatable).

1. The engine: LOVE 11.5 with the LuaNC patch set.

       git clone --depth 1 --branch 11.5 https://github.com/love2d/love.git deps/love
       git -C deps/love apply <sdk>/love/patches/0001-luanc-native.patch

2. The SDK:

       export LUANC_INTEROP_DIR=<sdk prefix>

3. Build, run, package:

       luamake love check
       luamake build
       luamake run
       luamake package

`luamake love check` validates the project without building.  The game also
runs unchanged under conventional `love .`.
]],
}

--- Write a new LOVE Native project into dir.  Returns the list of files.
function M.init_project(dir, opts)
  opts = opts or {}
  local name = opts.name or "starter"
  if not name:match("^[%w_%-%.]+$") then
    fail("love: invalid project name %q ([A-Za-z0-9_-.])", name)
  end
  if util.exists(dir) and #util.list_files(dir) > 0 then
    fail("love: %s is not empty (a new project needs an empty directory)", dir)
  end
  local files = {}
  for rel, content in pairs(INIT_FILES) do
    util.write_file(util.join(dir, rel), (content:gsub("@NAME@", name)))
    files[#files + 1] = rel
  end
  table.sort(files)
  return files
end

return M
