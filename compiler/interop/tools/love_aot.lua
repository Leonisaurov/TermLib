-- LuaNC Native SDK - LÖVE AOT registry generator.
--
-- Compiles the LÖVE engine's embedded Lua snippets and the game's Lua modules
-- ahead of time with LuaNC and emits one C file:
--
--   * lnc_aot_open(S, name, out)  resolves "script:<file>" and
--     "game:<relative path>" to a native closure;
--   * lnc_aot_setup(L)           registers the game modules in
--     package.preload (the launcher marks love._aot_game).
--
-- Nothing is parsed or compiled at run time: the executable only contains the
-- generated C functions.  The SDK's luaL_loadbufferx consults this registry
-- through lnc_sdk_set_aot_open, and rejects any chunk it does not know.
--
-- usage:
--   lua5.4 compiler/interop/tools/love_aot.lua \
--     --love <love source> --game <game dir> --out <love_aot.c>

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local compiler = here .. "/../.."
package.path = compiler .. "/src/?.lua;" ..
  compiler .. "/src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local emit = require("luanc.backend.c.emit")

local opts = {}
do
  local i = 1
  while arg and arg[i] do
    local a = arg[i]
    if a == "--love" then opts.love = arg[i + 1]; i = i + 2
    elseif a == "--game" then opts.game = arg[i + 1]; i = i + 2
    elseif a == "--out" then opts.out = arg[i + 1]; i = i + 2
    else io.stderr:write("love_aot: unknown argument " .. a .. "\n"); os.exit(1) end
  end
  if not opts.love or not opts.out then
    io.stderr:write("usage: love_aot.lua --love <love source> --out <file> [--game <dir>]\n")
    os.exit(1)
  end
end

local function readfile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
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
local snippets = {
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

local extras, registry = {}, {}
local function add(regkey, source, chunkname, modname)
  -- Game modules keep their require name so boot's `require("main")`, a
  -- literal, resolves statically to the compiled module.
  modname = modname or ("aot_" .. tostring(#extras + 1))
  extras[#extras + 1] = { name = modname, source = source, chunkname = chunkname }
  registry[#registry + 1] = { key = regkey, mod = modname }
end

for _, s in ipairs(snippets) do
  local path = opts.love .. "/" .. s.path
  local src = readfile(path)
  if not src then
    -- The snippet list covers several pinned LÖVE versions; a file that a
    -- version does not have is reported, never silently invented.
    io.stderr:write("love_aot: " .. path .. " not in this LÖVE tree, skipped\n")
  else
    add("script:" .. s.key, strip_wrapper(src), "@" .. s.path)
  end
end

if opts.game then
  -- Single-quoted for the shell: %q does not escape $ or backticks.
  local function shquote(x) return "'" .. x:gsub("'", "'\\''") .. "'" end
  opts.game = opts.game:gsub("/+$", "")
  local p = io.popen('find ' .. shquote(opts.game) .. ' -name "*.lua" -type f | sort')
  local files = {}
  for line in p:lines() do files[#files + 1] = line end
  p:close()
  for _, path in ipairs(files) do
    local rel = path:sub(#opts.game + 2)
    local src = readfile(path)
    if not src then error("love_aot: cannot read " .. path) end
    add("game:" .. rel, src, "@" .. rel, (rel:gsub("%.lua$", ""):gsub("/", ".")))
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

local result = driver.compile_project("return true", "@love_aot", {
  mode = "strict",
  manifest = true,
  extra_modules = extras,
  runtime_modules = runtime_modules,
  backend = function(merged) return { stage = "ir", ir = merged } end,
})

local units = emit.units(result.ir, {})
if #units ~= #extras + 1 then
  error(string.format("love_aot: expected %d units, got %d", #extras + 1, #units))
end

local out = {}
local function w(s) out[#out + 1] = s end
w("/* Generated by compiler/interop/tools/love_aot.lua - do not edit.")
w(" *")
w(" * AOT-compiled LÖVE engine snippets and game modules.  No Lua source is")
w(" * embedded: every module is native code emitted by LuaNC. */")
w('#include "luanc_rt.h"')
w('#include "luanc/lnc.h"')
w("#include <stdio.h>")
w("#include <string.h>")
w("")
w("/* The SDK's internal registry bridge (compiler/interop/src/lnc_internal.h). */")
w("typedef int (*lnc_aot_open_fn)(lnc_state *S, const char *name, lnc_value *out);")
w("void lnc_sdk_set_aot_open(lnc_aot_open_fn fn);")
w("void lnc_sdk_register_aot_module(lua_State *L, const char *name, const char *key);")
w("int lnc_sdk_push_aot(lua_State *L, const char *name);")
w("")
for i = 2, #units do w(units[i].code) end
w("")
w("static lnc_state *lnc_aot_state;")
w("")
w("static int lnc_aot_ensure(lnc_state *S) {")
w("  if (lnc_aot_state == S) return 1;")
w("  if (lnc_aot_state != NULL) {")
w('    fprintf(stderr, "luanc: AOT registry used from a second Lua state; this is not supported (LOVE_NATIVE.md)\\n");')
w("    return 0;")
w("  }")
w("  lnc_aot_state = S;")
for i = 2, #units do w(string.format("  lnc_unit_%d_init(S);", i - 1)) end
w("  return 1;")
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
w("  if (!lnc_aot_ensure(S)) return 0;")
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
w("void lnc_aot_setup(lua_State *L) {")
w("  lnc_sdk_set_aot_open(lnc_aot_open);")
for _, r in ipairs(registry) do
  local reqname = r.key:match("^game:(.*)%.lua$")
  if reqname then
    reqname = reqname:gsub("/", ".")
    w(string.format("  lnc_sdk_register_aot_module(L, %q, %q);", reqname, r.key))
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
f:close()
io.stderr:write(string.format("love_aot: wrote %s (%d modules, %d game modules)\n",
  opts.out, #registry, (function() local n = 0 for _, r in ipairs(registry) do if r.key:match("^game:") then n = n + 1 end end return n end)()))
