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

--- Tools the LuaMake lifecycle will call once the Interop checkpoint is
-- integrated (LUAMAKE_LOVE.md). LuaMake only reports whether they are
-- present; it never reimplements them.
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

--- Module graph of the game: the compiled set and the dependency edges.
-- require names are the relative path without extension; an unresolved
-- require is an error unless it names an engine module or a standard
-- library (LUAMAKE_LOVE.md, rule 2).
function M.module_graph(game_dir, manifest)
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
      if rel:match("%.lua$") and rel ~= M.MANIFEST then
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

--- Validate a LÖVE Native project and return its plan. Nothing is executed:
-- the engine patch and the AOT registry are the Interop agent's tools.
-- opts: { game = dir, engine = dir, sdk = dir }
function M.plan(opts)
  opts = opts or {}
  local game = M.discover(opts.game)
  local manifest = M.load_manifest(game.dir)
  local engine = M.engine_source(opts.engine
    or (manifest and manifest.engine and manifest.engine.source), manifest)
  local sdk = M.sdk_root(opts.sdk)
  local graph = M.module_graph(game.dir, manifest)
  return {
    framework = "love",
    experimental = true,
    game = game,
    manifest = manifest,
    engine = engine,
    sdk = sdk,
    modules = graph.modules,
    edges = graph.edges,
    targets = M.TARGETS,
    aot = util.join(sdk, "tools/love_aot.lua"),
    tools = M.toolchain(sdk),
  }
end

return M
