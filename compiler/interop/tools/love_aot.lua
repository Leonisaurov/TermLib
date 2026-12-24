-- LuaNC Native SDK - LÖVE AOT registry generator.
--
-- Compiles the LÖVE engine's embedded Lua snippets and the game's Lua modules
-- ahead of time with LuaNC and emits one C file:
--
--   * lnc_aot_open(S, name, out)  resolves "script:<file>" and
--     "game:<relative path>" to a native closure;
--   * lnc_aot_setup(L)           registers the game modules in
--     package.preload (the launcher marks love._aot_game);
--   * lnc_aot_build_identity()    returns the identity of this build.
--
-- Nothing is parsed or compiled at run time: the executable only contains the
-- generated C functions.  The SDK's luaL_loadbufferx consults this registry
-- through lnc_sdk_set_aot_open, and rejects any chunk it does not know.
--
-- usage:
--   lua5.4 compiler/interop/tools/love_aot.lua \
--     --love <love source> --manifest <love.project.lua> --out <love_aot.c>
--   lua5.4 compiler/interop/tools/love_aot.lua \
--     --love <love source> --game <game dir> --out <love_aot.c>
--
-- --target-os and --target-arch override the manifest's target in the build
-- identity (the same project built for another platform).
--
-- The manifest is the versioned, reproducible description of a LÖVE Native
-- project (LUAMAKE_LOVE.md, LOVE_NATIVE.md).  The ad-hoc --game form compiles
-- every *.lua under a directory and is kept for experiments.

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."

-- The LuaNC compiler library this tool drives.  Two layouts: a source tree
-- (tools/ sits at compiler/interop/tools, so the library is ../../src) and
-- an installed SDK prefix (the library is share/luanc/src next to tools/).
-- LUANC_COMPILER_DIR wins for anything else.
local function find_compiler_root()
  local env = os.getenv("LUANC_COMPILER_DIR")
  if env and env ~= "" then return env end
  for _, root in ipairs({ here .. "/../..", here .. "/../share/luanc" }) do
    local f = io.open(root .. "/src/luanc/driver.lua", "rb")
    if f then f:close(); return root end
  end
  return here .. "/../.."
end
local compiler = find_compiler_root()
package.path = compiler .. "/src/?.lua;" ..
  compiler .. "/src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local emit = require("luanc.backend.c.emit")

local MANIFEST_FORMAT = "luanc-love-project"
local MANIFEST_VERSION = 1

local opts = {}
do
  local i = 1
  while arg and arg[i] do
    local a = arg[i]
    if a == "--love" then opts.love = arg[i + 1]; i = i + 2
    elseif a == "--game" then opts.game = arg[i + 1]; i = i + 2
    elseif a == "--manifest" then opts.manifest = arg[i + 1]; i = i + 2
    elseif a == "--out" then opts.out = arg[i + 1]; i = i + 2
    elseif a == "--print-meta" then opts.print_meta = true; i = i + 1
    elseif a == "--target-os" then opts.target_os = arg[i + 1]; i = i + 2
    elseif a == "--target-arch" then opts.target_arch = arg[i + 1]; i = i + 2
    else io.stderr:write("love_aot: unknown argument " .. tostring(a) .. "\n"); os.exit(1) end
  end
  if not opts.love or not opts.out then
    io.stderr:write("usage: love_aot.lua --love <love source> --out <file> " ..
      "[--manifest <love.project.lua> | --game <dir>]\n")
    os.exit(1)
  end
  if opts.manifest and opts.game then
    io.stderr:write("love_aot: --manifest and --game are mutually exclusive\n")
    os.exit(1)
  end
end

local function fail(fmt, ...)
  io.stderr:write("love_aot: " .. string.format(fmt, ...) .. "\n")
  os.exit(1)
end

local function readfile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function exists(path)
  local f = io.open(path, "rb")
  if f then f:close(); return true end
  return false
end

-- Single-quoted for the shell: %q does not escape $ or backticks.
local function shquote(x) return "'" .. tostring(x):gsub("'", "'\\''") .. "'" end

local function dirname(path) return (path:match("^(.*)[/\\][^/\\]*$") or ".") end

local function join(dir, rel) return dir:gsub("/+$", "") .. "/" .. rel end

-- Exact 32-bit helpers: every intermediate stays below 2^53, so the result
-- is identical on every platform (doubles are IEEE, but a direct
-- `a * b % 2^32` would round).
local function mul32(a, b)
  local a0, a1 = a % 65536, math.floor(a / 65536)
  local b0, b1 = b % 65536, math.floor(b / 65536)
  return ((a1 * b0 + a0 * b1) % 65536 * 65536 + a0 * b0) % 4294967296
end
local function mul32hi(a, b)
  local a0, a1 = a % 65536, math.floor(a / 65536)
  local b0, b1 = b % 65536, math.floor(b / 65536)
  return a1 * b1 + math.floor(((a1 * b0 + a0 * b1) * 65536 + a0 * b0) / 4294967296)
end

-- FNV-1a 64 as two 32-bit halves: a stable content identity (verified
-- against the reference values), not a signature.
local function hash64(s)
  local P_LO, P_HI = 0x000001B3, 0x00000100 -- the FNV prime: 2^40 + 435
  local lo, hi = 0x84222325, 0xCBF29CE4      -- the FNV offset basis
  for i = 1, #s do
    local x = lo ~ s:byte(i)
    local carry = mul32hi(x, P_LO)
    lo = mul32(x, P_LO)
    hi = (mul32(hi, P_LO) + mul32(x, P_HI) + carry) % 4294967296
  end
  return string.format("%08x%08x", hi, lo)
end

local function sorted_keys(t)
  local ks = {}
  for k in pairs(t) do ks[#ks + 1] = k end
  table.sort(ks)
  return ks
end

------------------------------------------------------------------ manifest --

local MANIFEST_FIELDS = {
  format = true, version = true, name = true, entry = true, modules = true,
  assets = true, engine = true, runtime = true, native = true, target = true,
  optimize = true, identity = true, android = true,
}
local ENGINE_FIELDS = { love = true, love_commit = true, snippets = true }
local RUNTIME_FIELDS = { mode = true }
local TARGET_FIELDS = { os = true, arch = true }

local function check_fields(t, allowed, what)
  if type(t) ~= "table" then fail("%s must be a table", what) end
  for _, k in ipairs(sorted_keys(t)) do
    if not allowed[k] then
      fail("%s: unknown field %q (accepted: %s)", what, k,
        table.concat(sorted_keys(allowed), ", "))
    end
  end
end

-- A path relative to the project root: no absolute path, no "..", no empty
-- component.  Absolute paths would make the registry depend on where the
-- project lives, which breaks reproducibility.
local function check_relpath(path, what)
  if type(path) ~= "string" or path == "" then fail("%s must be a non-empty string", what) end
  if path:sub(1, 1) == "/" or path:match("^%a:[/\\]") then
    fail("%s must be relative to the project root, got %q", what, path)
  end
  for part in path:gmatch("[^/]+") do
    if part == ".." or part == "." then fail("%s must not contain %q: %q", what, part, path) end
  end
  if path:find("\\", 1, true) then fail("%s must use '/' separators: %q", what, path) end
  if path:find("//", 1, true) or path:sub(-1) == "/" then
    fail("%s has an empty component: %q", what, path)
  end
end

-- Sorted Lua files under a directory, relative to it.
local function find_lua_files(root, exclude)
  local files, lines = {}, {}
  local cmd = 'find ' .. shquote(root) .. ' -name "*.lua" -type f 2>/dev/null'
  -- io.popen can be missing, or present and raise ('popen' not supported,
  -- as on MSYS2's Lua): a failed pipe is the same as no pipe.
  local p = nil
  do
    local ok, handle = pcall(io.popen, cmd)
    if ok then p = handle end
  end
  if p then
    for line in p:lines() do lines[#lines + 1] = line end
    p:close()
  else
    -- Some Windows Lua builds have no io.popen.  system() still runs the
    -- MSYS shell there, so find writes to a temporary file and Lua reads it.
    local tmp = os.tmpname()
    if os.execute(cmd .. ' > ' .. shquote(tmp)) then
      local f = io.open(tmp, "rb")
      if f then
        for line in f:read("a"):gmatch("[^\r\n]+") do lines[#lines + 1] = line end
        f:close()
      end
    end
    os.remove(tmp)
  end
  for _, line in ipairs(lines) do
    local rel = line:sub(#root + 2):gsub("^%./", "")
    if not exclude[rel] then files[#files + 1] = rel end
  end
  table.sort(files)
  return files
end

local function load_manifest(path)
  local chunk, err = loadfile(path)
  if not chunk then fail("cannot load %s: %s", path, tostring(err)) end
  local ok, m = pcall(chunk)
  if not ok then fail("%s raised: %s", path, tostring(m)) end
  if type(m) ~= "table" then fail("%s must return a table", path) end
  check_fields(m, MANIFEST_FIELDS, "manifest")
  if m.format ~= MANIFEST_FORMAT then
    fail("format must be %q, got %q", MANIFEST_FORMAT, tostring(m.format))
  end
  if m.version ~= MANIFEST_VERSION then
    fail("unsupported manifest version %s (this tool reads %d)",
      tostring(m.version), MANIFEST_VERSION)
  end
  if type(m.name) ~= "string" or not m.name:match("^[%w_%-%.]+$") then
    fail("name must be a non-empty identifier ([A-Za-z0-9_-.])")
  end
  if m.entry ~= "main.lua" then
    -- LÖVE's boot requires the module "main"; anything else would not be the
    -- program the engine starts.
    fail("entry must be \"main.lua\" (LÖVE boots the module 'main'), got %q",
      tostring(m.entry))
  end
  check_fields(m.engine or {}, ENGINE_FIELDS, "engine")
  if type((m.engine or {}).love) ~= "string" then
    fail("engine.love must be the LÖVE version string, e.g. \"11.5\"")
  end
  check_fields(m.runtime or {}, RUNTIME_FIELDS, "runtime")
  local mode = (m.runtime or {}).mode or "strict"
  if mode ~= "strict" then
    -- A LÖVE Native executable is strict AOT: no compiler in the shipped game.
    fail("runtime.mode must be \"strict\" for LÖVE Native, got %q", tostring(mode))
  end
  check_fields(m.target or {}, TARGET_FIELDS, "target")
  if m.optimize ~= nil then
    if type(m.optimize) ~= "number" or m.optimize < 0 or m.optimize > 3 then
      fail("optimize must be a number 0..3")
    end
  end
  if m.identity ~= nil and type(m.identity) ~= "string" then
    fail("identity must be a string")
  end
  return m
end

-- The LÖVE tree's own version, so a manifest cannot claim an engine it was
-- not compiled against.
local function love_tree_version(love)
  local h = readfile(love .. "/src/common/version.h") or ""
  local v = h:match('LOVE_VERSION_STRING%s+"([^"]+)"')
  return v
end

------------------------------------------------------------------------ main --

local manifest
if opts.manifest then manifest = load_manifest(opts.manifest) end

local tree_version = love_tree_version(opts.love)
if not tree_version then fail("%s is not a LÖVE source tree (no src/common/version.h)", opts.love) end
local declared = manifest and manifest.engine.love or nil
if declared and declared ~= tree_version then
  fail("manifest declares LÖVE %s but the tree is %s", declared, tree_version)
end

-- LÖVE embeds its Lua files as C++ raw string literals so they can be
-- #included:  R"luastring"--( ... )luastring"--"
local function strip_wrapper(s)
  if s:sub(1, 12) == 'R"luastring"' then
    local first = s:find("\n", 1, true)
    local last = s:match("()%-%-%)luastring\"%-%-\"%s*$")
    if first and last then return s:sub(first + 1, last - 1) end
  end
  return s
end

-- Every embedded snippet, keyed by the name the engine loads it under.
local SNIPPETS = {
  { key = "boot.lua", path = "src/modules/love/boot.lua" },
  { key = "arg.lua", path = "src/modules/love/arg.lua" },
  { key = "callbacks.lua", path = "src/modules/love/callbacks.lua" },
  { key = "jitsetup.lua", path = "src/modules/love/jitsetup.lua" },
  { key = "nogame.lua", path = "src/scripts/nogame.lua" },
  { key = "wrap_Event.lua", path = "src/modules/event/wrap_Event.lua" },
  { key = "wrap_Math.lua", path = "src/modules/math/wrap_Math.lua" },
  { key = "wrap_Graphics.lua", path = "src/modules/graphics/wrap_Graphics.lua" },
  -- LÖVE 11.x only (12.0 folded the shader wrapper into wrap_Graphics).
  { key = "wrap_GraphicsShader.lua", path = "src/modules/graphics/wrap_GraphicsShader.lua" },
  { key = "Video.lua", path = "src/modules/graphics/wrap_Video.lua" },
  { key = "ImageData.lua", path = "src/modules/image/wrap_ImageData.lua" },
  { key = "RandomGenerator.lua", path = "src/modules/math/wrap_RandomGenerator.lua" },
  { key = "Data.lua", path = "src/modules/data/wrap_Data.lua" },
  { key = "SoundData.lua", path = "src/modules/sound/wrap_SoundData.lua" },
}

local extras, registry, module_meta = {}, {}, {}
local extra_by_chunk = {}
local function add(regkey, source, chunkname, modname, relpath)
  -- Game modules keep their require name so boot's `require("main")`, a
  -- literal, resolves statically to the compiled module.
  modname = modname or ("aot_" .. tostring(#extras + 1))
  -- A module reachable under two names is one unit: the second name becomes
  -- a registry alias (same key, same compiled module), not a second copy.
  local prev = extra_by_chunk[chunkname]
  if not prev then
    extras[#extras + 1] = { name = modname, source = source, chunkname = chunkname }
    extra_by_chunk[chunkname] = modname
  else
    modname = prev
  end
  registry[#registry + 1] = { key = regkey, mod = modname }
  module_meta[#module_meta + 1] = { key = regkey, path = relpath or chunkname,
    hash = hash64(source), bytes = #source }
end

-- Engine snippets, from the tree.  `only` is an optional whitelist from the
-- manifest; a snippet the tree does not have is reported, never invented.
local only = manifest and manifest.engine.snippets
local only_set = nil
if only ~= nil and only ~= "auto" then
  if type(only) ~= "table" then fail("engine.snippets must be \"auto\" or a list") end
  only_set = {}
  for _, k in ipairs(only) do only_set[k] = true end
end
local present = {}
for _, s in ipairs(SNIPPETS) do
  local path = join(opts.love, s.path)
  local src = readfile(path)
  if src then
    present[s.key] = true
    if not only_set or only_set[s.key] then
      local body = strip_wrapper(src)
      -- A wrapped snippet that is not unwrapped compiles to a call of the
      -- global R with the string "luastring": it would fail at startup (or,
      -- silently, never do what the engine expects).
      if body:sub(1, 10) == 'R"luastring"' then
        fail("cannot unwrap the embedded Lua of %s", path)
      end
      add("script:" .. s.key, body, "@" .. s.path, nil, s.path)
    end
  elseif only_set and only_set[s.key] then
    fail("engine snippet %q was requested but %s does not exist", s.key, path)
  end
end
if only_set then
  for k in pairs(only_set) do
    if not present[k] then fail("engine snippet %q is not part of LÖVE %s", k, tree_version) end
  end
end

-- Game modules.  With a manifest they are the declared list (or, by default,
-- every *.lua under the project root); without one, every *.lua under --game.
local game_root, game_files = nil, {}
local excluded = {}
if opts.manifest then
  game_root = dirname(opts.manifest)
  -- Exclude exactly this manifest file (and only it), wherever it is given
  -- from: a file that happens to share its name is still a module.
  do
    local mpath = opts.manifest:gsub("^%./", "")
    local groot = game_root == "." and "" or game_root
    if groot == "" then
      excluded[mpath] = true
    elseif mpath:sub(1, #groot + 1) == groot .. "/" then
      excluded[mpath:sub(#groot + 2)] = true
    else
      excluded[mpath] = true
    end
  end
  game_files = find_lua_files(game_root, excluded)
  if manifest.modules then
    if type(manifest.modules) ~= "table" then fail("modules must be a list") end
    local declared_set, seen = {}, {}
    for i, rel in ipairs(manifest.modules) do
      check_relpath(rel, "modules[" .. i .. "]")
      if seen[rel] then fail("module %q is declared twice", rel) end
      seen[rel] = true
      declared_set[rel] = true
      if not exists(join(game_root, rel)) then fail("module %q does not exist", rel) end
    end
    local kept = {}
    for _, rel in ipairs(game_files) do
      if declared_set[rel] then kept[#kept + 1] = rel end
    end
    for _, rel in ipairs(manifest.modules) do
      if not rel:match("%.lua$") then fail("module %q is not a .lua file", rel) end
    end
    game_files = kept
  end
else
  game_root = (opts.game:gsub("/+$", ""))
  game_files = find_lua_files(game_root, {})
end

if manifest then
  local has_entry = false
  for _, rel in ipairs(game_files) do if rel == manifest.entry then has_entry = true end end
  if not has_entry then fail("the entry point %q is not among the modules", manifest.entry) end
end

-- One key per module; a module required by two names would be compiled twice
-- with different chunk names and one of them would shadow the other.
local seen_keys = {}
for _, rel in ipairs(game_files) do
  local key = "game:" .. rel
  if seen_keys[key] then fail("duplicate module key %q", key) end
  seen_keys[key] = true
  local src = readfile(join(game_root, rel))
  if not src then fail("cannot read module %s", join(game_root, rel)) end
  add(key, src, "@" .. rel, (rel:gsub("%.lua$", ""):gsub("/", ".")), rel)
end
if #game_files == 0 then fail("no game module found under %s", game_root) end

-- Assets: listed, checked and hashed.  The registry does not embed them (LÖVE
-- reads them through love.filesystem); the hash pins what the project ships.
local assets = {}
if manifest and manifest.assets then
  if type(manifest.assets) ~= "table" then fail("assets must be a list") end
  local seen = {}
  for i, rel in ipairs(manifest.assets) do
    check_relpath(rel, "assets[" .. i .. "]")
    if seen[rel] then fail("asset %q is declared twice", rel) end
    seen[rel] = true
    local data = readfile(join(game_root, rel))
    if not data then fail("asset %q does not exist", rel) end
    assets[#assets + 1] = { path = rel, hash = hash64(data), bytes = #data }
  end
end

-- Every engine module the snippets may require resolves at run time through
-- package.preload; the compiler must not look for their source.
local runtime_modules = {}
for _, name in ipairs({
  "love", "love.arg", "love.callbacks", "love.filesystem", "love.system",
  "love.nogame", "love.event", "love.math", "love.graphics", "love.video",
  "love.window", "love.data", "love.image", "love.sound", "love.audio",
  "love.timer", "love.keyboard", "love.mouse", "love.touch", "love.joystick",
  "love.physics", "love.sensor", "love.thread", "love.font", "love.jitsetup",
  -- standard libraries the engine snippets require by name
  "utf8", "string", "table", "math", "os", "io", "coroutine", "debug", "package",
  -- optional game configuration loaded by boot through a literal require
  "conf",
}) do runtime_modules[name] = true end

local optimize = manifest and manifest.optimize or 1
-- A game module requires another one by name ("levels/sequence" or
-- "levels.sequence"): resolve both against the game root, exactly as the
-- filesystem would.
local function read_game_module(name)
  local rel = name:gsub("%.", "/")
  -- The chunk name is the module's path relative to the game root, the same
  -- one the manifest's game files use: that is what lets the driver see both
  -- names as one module.
  for _, cand in ipairs({ rel .. ".lua", rel .. "/init.lua" }) do
    local src = readfile(join(game_root, cand))
    if src then return src, "@" .. cand end
  end
  return nil
end

local result = driver.compile_project("return true", "@love_aot", {
  mode = "strict",
  manifest = true,
  optimize = optimize,
  extra_modules = extras,
  runtime_modules = runtime_modules,
  read_module = read_game_module,
  backend = function(merged) return { stage = "ir", ir = merged } end,
})

local units = emit.units(result.ir, { optimize = optimize })
if #units ~= #extras + 1 then
  error(string.format("love_aot: expected %d units, got %d", #extras + 1, #units))
end

-- Build identity: what was compiled, from where, with which engine/runtime.
local signature = require("luanc.backend.c.signature")
local runtime_sig = signature.runtime(emit.runtime_dir, signature.SOURCES)
local love_commit = manifest and manifest.engine.love_commit or "unspecified"
local target = (manifest and manifest.target) or {}
local target_os = opts.target_os or target.os or "host"
local target_arch = opts.target_arch or target.arch or "host"
local identity = string.format(
  "love-native %s love=%s commit=%s optimize=%d target=%s-%s compiler=%s abi=%s%s",
  manifest and manifest.name or "ad-hoc", tree_version, love_commit, optimize,
  target_os, target_arch, driver.VERSION, emit.DYNABI,
  (manifest and manifest.identity) and (" " .. manifest.identity) or "")
-- The runtime signature is a content hash of the runtime sources: it changes
-- whenever the engine underneath changes.  The ABI string is part of the
-- identity too, so an ABI change always invalidates the registry.
identity = identity .. " runtime=" .. runtime_sig

local out = {}
local function w(s) out[#out + 1] = s end
w("/* Generated by compiler/interop/tools/love_aot.lua - do not edit.")
w(" *")
w(" * AOT-compiled LÖVE engine snippets and game modules.  No Lua source is")
w(" * embedded: every module is native code emitted by LuaNC.")
w(" *")
w(" * build identity: " .. identity)
w(" *")
w(" * modules (key, sha-less content hash, bytes):")
for _, m in ipairs(module_meta) do
  w(string.format(" *   %-40s %s %8d  %s", m.key, m.hash, m.bytes, m.path))
end
for _, a in ipairs(assets) do
  w(string.format(" *   asset %-34s %s %8d", a.path, a.hash, a.bytes))
end
w(" */")
w('#include "luanc_rt.h"')
w('#include "luanc/lnc.h"')
w("#include <stdio.h>")
w("#include <string.h>")
w("")
w("/* The SDK's internal registry bridge (compiler/interop/src/lnc_internal.h). */")
w("typedef int (*lnc_aot_open_fn)(lnc_state *S, const char *name, lnc_value *out);")
w("void lnc_sdk_set_aot_open(lua_State *L, lnc_aot_open_fn fn);")
w("void lnc_sdk_register_aot_module(lua_State *L, const char *name, const char *key);")
w("int lnc_sdk_push_aot(lua_State *L, const char *name);")
w("")
for i = 2, #units do w(units[i].code) end
w("")
w("/* Constant pools are per state and created on first use (lnc_aot_pool):")
w(" * the engine's main state and every love.thread state share the machine")
w(" * code but not the constants, and a state pays only for what it runs. */")
w("")
w("/* The identity of this build, for audits and diagnostics. */")
w("const char *lnc_aot_build_identity(void) {")
w(string.format("  return %q;", identity))
w("}")
w("")
w("/* luax_runwrapper lives in liblove, a shared library, while this registry")
w(" * is linked into the executable, whose symbols are hidden by default:")
w(" * the entry must be exported explicitly. */")
w("#if defined(_WIN32)")
w("#define LNC_AOT_EXPORT __declspec(dllexport)")
w("#elif defined(__GNUC__)")
w("#define LNC_AOT_EXPORT __attribute__((visibility(\"default\")))")
w("#else")
w("#define LNC_AOT_EXPORT")
w("#endif")
w("LNC_AOT_EXPORT int lnc_aot_push_named(lua_State *L, const char *name) {")
w("  char key[512];")
w('  snprintf(key, sizeof(key), "script:%s", name);')
w("  return lnc_sdk_push_aot(L, key);")
w("}")
w("")
w("/* Entry for love.filesystem.load: game modules are keyed by relative path. */")
w("LNC_AOT_EXPORT int lnc_aot_push_game(lua_State *L, const char *name) {")
w("  char key[512];")
w('  snprintf(key, sizeof(key), "game:%s", name);')
w("  return lnc_sdk_push_aot(L, key);")
w("}")
w("")
w("int lnc_aot_open(lnc_state *S, const char *name, lnc_value *out) {")
w("  static const struct { const char *name; lnc_value (*open)(lnc_state *); } table[] = {")
for i, r in ipairs(registry) do
  w(string.format("    { %q, lnc_unit_%d_open },", r.key, i))
end
w("  };")
w("  char norm[512];")
w("  int i;")
w('  if (strncmp(name, "script:", 7) == 0 || strncmp(name, "game:", 5) == 0) {')
w('    snprintf(norm, sizeof(norm), "%s", name);')
w('  } else if (strncmp(name, "=[love \\"", 8) == 0) {')
w('    size_t n = strlen(name + 8);')
w('    if (n >= 2 && name[8 + n - 2] == \'"\' && name[8 + n - 1] == \']\') n -= 2;')
w('    snprintf(norm, sizeof(norm), "script:%.*s", (int)n, name + 8);')
w("  } else if (name[0] == '@') {")
w('    snprintf(norm, sizeof(norm), "game:%s", name + 1);')
w("  } else {")
w("    return 0; /* not an AOT chunk name */")
w("  }")
w("  for (i = 0; i < (int)(sizeof(table) / sizeof(table[0])); i++) {")
w("    if (strcmp(table[i].name, norm) == 0) { *out = table[i].open(S); return 1; }")
w("  }")
w("  return 0;")
w("}")
w("")
w("/* Called from main and from every love.thread state (LuaThread.cpp), both")
w(" * inside liblove: export it like the push functions above. */")
w("LNC_AOT_EXPORT void lnc_aot_setup(lua_State *L) {")
w("  lnc_sdk_set_aot_open(L, lnc_aot_open);")
for _, r in ipairs(registry) do
  local rel = r.key:match("^game:(.*)%.lua$")
  if rel then
    -- Every name the file can be required by: the path with dots and with
    -- slashes, and for an init.lua also its directory ("libs.suit" is
    -- libs/suit/init.lua).  One registry key, several preload entries.
    local names, seen_name = {}, {}
    local function reg(n)
      if seen_name[n] then return end
      seen_name[n] = true
      names[#names + 1] = n
    end
    reg(rel:gsub("/", "."))
    reg(rel)
    local dir = rel:match("^(.*)/init$")
    if dir then reg(dir:gsub("/", ".")); reg(dir) end
    for _, n in ipairs(names) do
      w(string.format("  lnc_sdk_register_aot_module(L, %q, %q);", n, r.key))
    end
  end
end
-- Lua 5.1 conveniences for LÖVE games (COMPAT_51.md): aliases only, never
-- a second language runtime.
w("  lua_getglobal(L, \"table\");")
w("  if (lua_istable(L, -1)) {")
w("    lua_getfield(L, -1, \"unpack\");")
w("    if (lua_isfunction(L, -1)) lua_setglobal(L, \"unpack\"); else lua_pop(L, 1);")
w("  }")
w("  lua_pop(L, 1);")
w("}")
w("")

local f = assert(io.open(opts.out, "wb"))
f:write(table.concat(out, "\n"))
f:close() -- flush now: a reader that stops early must not truncate the registry

local ngame = 0
for _, r in ipairs(registry) do if r.key:match("^game:") then ngame = ngame + 1 end end
io.stderr:write(string.format("love_aot: wrote %s (%d modules, %d game modules)\n",
  opts.out, #registry, ngame))
if opts.print_meta then
  io.write(identity, "\n")
  for _, m in ipairs(module_meta) do
    io.write(string.format("module %-40s %s %8d\n", m.key, m.hash, m.bytes))
  end
  for _, a in ipairs(assets) do
    io.write(string.format("asset  %-40s %s %8d\n", a.path, a.hash, a.bytes))
  end
end
