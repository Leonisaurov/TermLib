-- LOVE Native: the LuaMake side of the LÖVE contract.
--
-- The contract is published by the Interop agent
-- (compiler/interop/LUAMAKE_LOVE.md on its branch). LÖVE is explicit and
-- experimental: set_framework("love") or --framework=love, never an
-- auto-detected default. This module owns discovery, manifest validation,
-- engine/SDK detection, the module graph and the target plan. The patched
-- engine and the AOT registry are the Interop agent's implementation;
-- LuaMake only calls their published tools once their tree is coordinated.

local util = require("luamake.util")
local evaluator = require("luamake.evaluator")

local M = {}

M.MANIFEST = "love.project.lua"
M.FORMAT = "luanc-love-project"
M.VERSION = 1

-- Targets of the plan, in dependency order (LUAMAKE_LOVE.md, target graph).
M.TARGETS = { "love_engine", "love_aot", "love_game", "love_assets", "love_package" }

local function fail(fmt, ...)
  error(string.format(fmt, ...), 0)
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

--- The LuaNC Native SDK tree (the Interop work). It is not part of this
-- branch: a missing tree is a diagnostic naming the path.
function M.sdk_root(path)
  path = path or "compiler/interop"
  if not util.is_dir(path) then
    fail("love: LuaNC Native SDK not found at %s", path)
  end
  return path
end

--- Tools the LuaMake lifecycle calls for the native pipeline
-- (LUAMAKE_LOVE.md).  LuaMake only reports whether they are present; it
-- never reimplements them.
M.TOOLS = {
  { name = "aot", path = "tools/love_aot.lua" },
  { name = "cli", path = "tools/love_native_cli.lua" },
  { name = "install", path = "tools/install_sdk.sh" },
  { name = "build", path = "love/love_native_build.sh" },
  { name = "package", path = "love/package_love_native.sh" },
}

--- Presence of each tool under `sdk`, in a fixed order.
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
                rel, dep.line, dep.name, resolved)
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
          rel, dep.line, dep.kind == "require" and "require" or "love.filesystem.load", dep.name)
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
  local engine = M.engine_source(opts.engine
    or (manifest and manifest.engine and manifest.engine.source), manifest)
  local sdk = M.sdk_root(opts.sdk or os.getenv("LUANC_INTEROP_DIR"))
  local build_dir = opts.build_dir or util.join(game.dir, "build/love")
  local graph = M.module_graph(game.dir, manifest, { engine, build_dir })
  return {
    framework = "love",
    experimental = true,
    game = game,
    manifest = manifest,
    engine = engine,
    sdk = sdk,
    build_dir = build_dir,
    modules = graph.modules,
    edges = graph.edges,
    targets = M.TARGETS,
    aot = util.join(sdk, "tools/love_aot.lua"),
    tools = M.toolchain(sdk),
  }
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
-- Returns the registry path.
function M.registry(plan, opts)
  opts = opts or {}
  -- Absolute paths: CMake resolves a relative source file against the engine
  -- tree, and the tools may run with any cwd.
  local out = util.absolute(opts.registry or util.join(plan.build_dir, "love_aot.c"))
  util.mkdir_p(util.dirname(out))
  -- Generate next to the target and replace it only when the bytes change:
  -- an unchanged registry must not trigger a recompile (incremental build).
  local tmp = out .. ".tmp"
  local cmd = {
    M.lua_host(), util.absolute(sdk_tool(plan, "tools/love_aot.lua")),
    "--love", util.absolute(plan.engine), "--out", tmp,
  }
  if plan.manifest then
    cmd[#cmd + 1] = "--manifest"
    cmd[#cmd + 1] = util.absolute(util.join(plan.game.dir, M.MANIFEST))
  else
    cmd[#cmd + 1] = "--game"
    cmd[#cmd + 1] = util.absolute(plan.game.dir)
  end
  for i, part in ipairs(cmd) do cmd[i] = util.shell_quote(part) end
  -- An installed SDK keeps the runtime at <sdk>/runtime; the compiler
  -- library finds it there only when told (the documented prefix contract).
  local env = ""
  local runtime = util.join(plan.sdk, "runtime")
  local runtime_env = os.getenv("LUANC_RUNTIME_DIR")
  if (not runtime_env or runtime_env == "") and util.exists(util.join(runtime, "luanc_rt.h")) then
    env = "LUANC_RUNTIME_DIR=" .. util.shell_quote(runtime) .. " "
  end
  if not util.exec(env .. table.concat(cmd, " ")) then
    fail("love: the AOT registry could not be generated from %s", plan.game.dir)
  end
  local generated = util.read_file(tmp) or ""
  if generated ~= (util.read_file(out) or "") then
    util.write_file(out, generated)
  end
  os.remove(tmp)
  return out
end

--- Build the engine and the game: registry, then CMake.  Returns
-- { executable, registry, build_dir, log }.
function M.build(plan, opts)
  opts = opts or {}
  local build_dir = util.absolute(plan.build_dir)
  util.mkdir_p(build_dir)
  local registry = M.registry(plan, {
    registry = opts.registry and util.absolute(opts.registry)
      or util.join(build_dir, "love_aot.c"),
  })
  local script = util.absolute(sdk_tool(plan, "love/love_native_build.sh"))
  local log = util.join(build_dir, "build.log")
  local cmd = table.concat({
    "bash", util.shell_quote(script), util.shell_quote(util.absolute(plan.engine)),
    util.shell_quote(build_dir), util.shell_quote(registry),
    util.shell_quote(util.absolute(plan.sdk)), tostring(opts.jobs or 4),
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
  local exe = text:match("executable: ([^\n]+)%s*$")
  if not exe then fail("love: the build log has no executable line (%s)", log) end
  return { executable = util.absolute(exe), registry = registry, build_dir = build_dir, log = log }
end

--- Directories holding the shared libraries of the build, for LD_LIBRARY_PATH
-- (the build has no RPATH on purpose: a distribution must not point back).
function M.library_path(build_dir)
  local dirs, seen = {}, {}
  for _, file in ipairs(util.list_files(build_dir)) do
    -- The packaged copies come from a previous package run, not the build.
    if not file:match("/package/") and (file:match("%.so$") or file:match("%.so%.")) then
      local dir = util.absolute(util.dirname(file))
      if not seen[dir] then seen[dir] = true; dirs[#dirs + 1] = dir end
    end
  end
  table.sort(dirs)
  return table.concat(dirs, ":")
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
  local exclude = { plan.engine, plan.build_dir, util.join(game, ".git") }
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

--- Package the built game: executable, engine library, assets and licenses.
-- Returns the package directory.
function M.package(plan, artifact, opts)
  opts = opts or {}
  local out = util.absolute(opts.out or util.join(plan.build_dir, "package"))
  local data = M.stage_assets(plan)
  local script = util.absolute(sdk_tool(plan, "love/package_love_native.sh"))
  -- Licenses: the engine's own text and the SDK's notices, when present.
  local licenses = util.absolute(util.join(plan.build_dir, "licenses"))
  util.remove_all(licenses, util.absolute(plan.build_dir))
  util.mkdir_p(licenses)
  for _, src in ipairs({ util.join(plan.engine, "license.txt"),
                         util.join(util.absolute(plan.sdk), "doc/LICENSES.md"),
                         util.join(util.absolute(plan.sdk), "VERSION") }) do
    if util.exists(src) then
      util.write_file(util.join(licenses, util.basename(src)), util.read_file(src) or "")
    end
  end
  local libpath = M.library_path(plan.build_dir)
  local cmd = table.concat({
    "LD_LIBRARY_PATH=" .. util.shell_quote(libpath),
    "bash", util.shell_quote(script), "portable",
    util.shell_quote(util.absolute(artifact.executable)), util.shell_quote(data),
    util.shell_quote(out), util.shell_quote(licenses),
  }, " ")
  if not util.exec(cmd) then fail("love: packaging failed (%s)", out) end
  return out
end

--- Run the built game with the staged assets.  Returns success, exit code.
function M.run(plan, artifact, opts)
  opts = opts or {}
  local data = M.stage_assets(plan)
  local libpath = M.library_path(plan.build_dir)
  local cmd = table.concat({
    "LD_LIBRARY_PATH=" .. util.shell_quote(libpath),
    util.shell_quote(util.absolute(artifact.executable)), util.shell_quote(data),
  }, " ")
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
local player = { x = 320, y = 240, speed = 220 }
local stars = {}
for i = 1, 60 do
  stars[i] = { x = math.random(640), y = math.random(480), s = math.random() * 2 + 0.5 }
end

function love.load()
  love.window.setTitle("@NAME@")
  love.graphics.setBackgroundColor(0.04, 0.05, 0.09)
end

function love.update(dt)
  local dx, dy = 0, 0
  if love.keyboard.isDown("left", "a") then dx = dx - 1 end
  if love.keyboard.isDown("right", "d") then dx = dx + 1 end
  if love.keyboard.isDown("up", "w") then dy = dy - 1 end
  if love.keyboard.isDown("down", "s") then dy = dy + 1 end
  player.x = math.max(10, math.min(630, player.x + dx * player.speed * dt))
  player.y = math.max(10, math.min(470, player.y + dy * player.speed * dt))
  for _, st in ipairs(stars) do st.y = (st.y + st.s * 12 * dt) % 480 end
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
