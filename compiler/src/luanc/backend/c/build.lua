-- Build orchestration for the C backend: writes the generated unit to a
-- temporary directory and invokes the C compiler.  The compiler is a
-- normal external toolchain (cc/gcc/clang); nothing is bundled.
local M = {}
local profile = require("luanc.profile")

local function shquote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- Runs a command.  With a phase (and LUANC_DYNPROFILE set) the wall time
-- of the subprocess is appended to the profile log: cc's cost is not this
-- process's CPU time, so os.clock cannot see it.
local function run(cmd, phase)
  local profile = os.getenv("LUANC_DYNPROFILE")
  if phase and profile and profile ~= "" then
    cmd = string.format(
      't0=$(date +%%s%%N); %s; st=$?; t1=$(date +%%s%%N); ' ..
      'echo "front phase=%s us=$(( (t1-t0)/1000 ))" >> %s; exit $st',
      cmd, phase, shquote(profile))
    require("luanc.profile").flush()
  end
  local ok, why, code = os.execute(cmd)
  local success = ok == true or ok == 0
  return success, code or why
end

local function mkdir(path)
  local ok = run("mkdir -p " .. shquote(path))
  if not ok then error("cannot create build directory " .. path, 0) end
end

local function write_file(path, data)
  local f, err = io.open(path, "wb")
  if not f then error(err, 0) end
  f:write(data)
  f:close()
end

local function tempdir()
  local base = os.getenv("TMPDIR") or "/tmp"
  local name = string.format("luanc-%d-%d-%d", os.time(), math.random(1, 1000000),
    math.floor((os.clock() * 1000000) % 1000000))
  return base:gsub("/$", "") .. "/" .. name
end

local OPT_FLAGS = { [0] = "-O0", [1] = "-O1", [2] = "-O2", [3] = "-O3" }

local RUNTIME_SOURCES = require("luanc.backend.c.signature").SOURCES

local function readfile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function copyfile(src, dst)
  local data = readfile(src)
  if not data then return false end
  local f = io.open(dst, "wb")
  if not f then return false end
  f:write(data)
  f:close()
  return true
end

-- Everything the runtime objects depend on: a cached object built against
-- different runtime text must never be reused.
local function runtime_signature(runtime)
  return require("luanc.backend.c.signature").runtime(runtime, RUNTIME_SOURCES)
end

-- Module units include luanc_rt.h only, so a change to a runtime .c file
-- does not invalidate them.
local function header_signature(runtime)
  return require("luanc.backend.c.signature").header(runtime)
end

local function compiler_output(cc, arg)
  local pipe = io.popen(cc .. " " .. arg .. " 2>&1", "r")
  if not pipe then return nil end
  local output = pipe:read("*a") or ""
  local ok, _, code = pipe:close()
  if not ok or (code ~= nil and code ~= 0) then return nil end
  return (output:gsub("%s+$", ""))
end

-- Compiler version text alone is not a stable identity either: a wrapper or
-- compiler can change while keeping the same version/target response. For a
-- simple executable command, include the resolved executable's SHA-256.
-- Compound commands (for example `ccache gcc`) are deliberately uncacheable
-- until their complete wrapper chain can be fingerprinted safely.
function M.compiler_identity(cc)
  cc = cc or os.getenv("CC") or "cc"
  if cc:match("[^%w_./+-]") then return nil end
  local version = compiler_output(cc, "--version")
  local target = compiler_output(cc, "-dumpmachine")
  if not version or version == "" or not target or target == "" then return nil end
  local resolved = cc:find("/", 1, true) and cc or compiler_output("command -v", shquote(cc))
  if not resolved or resolved == "" or resolved:find("\n", 1, true) then return nil end
  local digest_line = compiler_output("sha256sum", shquote(resolved))
  local digest = digest_line and digest_line:match("^([%da-fA-F]+)%s+") or nil
  if not digest then
    digest_line = compiler_output("shasum", "-a 256 " .. shquote(resolved))
    digest = digest_line and digest_line:match("^([%da-fA-F]+)%s+") or nil
  end
  if not digest or #digest ~= 64 then return nil end
  return "cc-identity-v2:" .. #cc .. ":" .. cc .. ":" .. #resolved .. ":" .. resolved ..
    ":" .. #digest .. ":" .. digest .. ":" .. #version .. ":" .. version ..
    ":" .. #target .. ":" .. target
end

-- The runtime knows its own content signature (see signature.lua): it is
-- compiled in, exported by dynamic modules and checked when one is loaded.
local function runtime_sig_define(sig)
  return "-DLNC_RUNTIME_SIG=" .. shquote('"' .. sig .. '"')
end

-- Package-required hosts pin a manifest and build identity into the generated
-- runtime.  These values come from the package builder, not a manifest the
-- application supplies at run time.  Quote each define as one shell argument
-- and encode every byte as a valid C string literal.
local function package_c_string(value)
  local out = { '"' }
  for i = 1, #value do
    local b = value:byte(i)
    if b == 34 then out[#out + 1] = '\\"'
    elseif b == 92 then out[#out + 1] = '\\\\'
    elseif b == 10 then out[#out + 1] = '\\n'
    elseif b == 13 then out[#out + 1] = '\\r'
    elseif b == 9 then out[#out + 1] = '\\t'
    elseif b < 32 or b > 126 then out[#out + 1] = string.format('\\%03o', b)
    else out[#out + 1] = string.char(b) end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

local function fastlib_package_flags(pkg)
  if not pkg then return "" end
  local macros = {
    { "LNC_FASTLIB_PACKAGE_REQUIRED", "1", false },
    { "LNC_FASTLIB_PACKAGE_MANIFEST_SHA256", pkg.manifest_sha256 },
    { "LNC_FASTLIB_PACKAGE_CC_IDENTITY", pkg.cc_identity },
    { "LNC_FASTLIB_PACKAGE_CFLAGS", pkg.cflags },
    { "LNC_FASTLIB_PACKAGE_CACHE_KEY", pkg.cache_key },
    { "LNC_FASTLIB_PACKAGE_SOURCE_ID", pkg.source_id },
    { "LNC_FASTLIB_PACKAGE_SOURCE_SHA256", pkg.source_sha256 },
    { "LNC_FASTLIB_PACKAGE_COMPILER_ID", pkg.compiler_id },
    { "LNC_FASTLIB_PACKAGE_COMPILER_SHA256", pkg.compiler_sha256 },
    { "LNC_FASTLIB_PACKAGE_FRONTEND_SHA256", pkg.frontend_sha256 },
  }
  local flags = {}
  for _, macro in ipairs(macros) do
    local name, value, as_string = macro[1], macro[2], macro[3]
    if value == nil or value == "" then
      error("incomplete fastlib package identity: " .. name, 0)
    end
    flags[#flags + 1] = shquote("-D" .. name .. "=" ..
      (as_string == false and value or package_c_string(value)))
  end
  return " " .. table.concat(flags, " ")
end

local function experimental_ir_flag(mode, cflags, enabled)
  if mode == "dynamic" and (enabled or os.getenv("LUANC_EXPERIMENTAL_IR_INTERP") == "1") then
    return cflags .. " -DLNC_EXPERIMENTAL_IR_INTERP=1"
  end
  return cflags
end

local function raylib_settings(opts)
  if not (opts and opts.raylib) then return "", "" end
  if (opts.mode or "strict") ~= "strict" or opts.shared then
    error("--raylib is supported only for strict AOT executables", 0)
  end
  local ccflags = " -DLNC_WITH_RAYLIB=1"
  local ldflags = os.getenv("LUANC_RAYLIB_LDFLAGS") or "-lraylib"
  return ccflags, ldflags
end

local function native_module_settings(opts)
  local modules = (opts and opts.native_modules) or {}
  require("luanc.native_modules").validate(modules, (opts and opts.mode) or "strict",
    opts and opts.emit, opts and opts.shared)
  if #modules == 0 then return {}, "" end
  local inputs = {}
  for _, module in ipairs(modules) do
    if not readfile(module.path) then
      error("cannot read native module library '" .. module.path .. "'", 0)
    end
    inputs[#inputs + 1] = module.path
  end
  return inputs, os.getenv("LUANC_NATIVE_LDFLAGS") or ""
end

-- Opt-in dead-section experiment for strict AOT. Keep the compile flags and
-- linker choice together so runtime/unit object cache keys and the whole
-- artifact cache can distinguish this build from the default. Dynamic mode
-- exports runtime symbols for loaded modules and must keep its normal link.
local function section_gc_settings(mode, shared)
  if os.getenv("LUANC_EXPERIMENTAL_GC_SECTIONS") ~= "1" then
    return "", "", ""
  end
  -- The driver defaults to strict mode before invoking the backend, but
  -- direct backend callers may omit `opts.mode` when using that default.
  mode = mode or "strict"
  if mode ~= "strict" or shared then
    error("LUANC_EXPERIMENTAL_GC_SECTIONS=1 is supported only for strict AOT", 0)
  end
  local pipe = io.popen("uname -s 2>/dev/null")
  local platform = pipe and pipe:read("*l") or nil
  if pipe then pipe:close() end
  if platform == "Linux" then
    return " -ffunction-sections -fdata-sections", " -Wl,--gc-sections",
      "strict-gc-sections-v1:linux:gnu-gc-sections"
  end
  error("LUANC_EXPERIMENTAL_GC_SECTIONS=1 has no verified linker flags for " ..
    tostring(platform or "unknown platform"), 0)
end

function M.section_gc_cache_key(mode)
  local _, _, key = section_gc_settings(mode)
  return key
end

-- Builds several C translation units (one per module, see emit.units) into
-- one executable.  Every object - runtime and module units - is cached by
-- content when opts.cache is set, so rebuilding a project after changing
-- one module recompiles only that module and relinks.
function M.build_units(units, opts)
  opts = opts or {}
  local emit = require("luanc.backend.c.emit")
  local runtime = emit.runtime_dir
  local dir = tempdir()
  mkdir(dir)
  local cc = opts.cc or os.getenv("CC") or "cc"
  local opt = OPT_FLAGS[opts.optimize or 1] or "-O1"
  local output = opts.output or "a.out"
  local cflags = opts.cflags or os.getenv("LUANC_CFLAGS") or ""
  local native_inputs, native_ldflags = native_module_settings(opts)
  cflags = experimental_ir_flag(opts.mode, cflags, opts.experimental_ir_interpreter)
  cflags = cflags .. fastlib_package_flags(opts.fastlib_package)
  local raylib_cflags, raylib_ldflags = raylib_settings(opts)
  cflags = cflags .. raylib_cflags
  local section_cflags, section_ldflags = section_gc_settings(opts.mode, opts.shared)
  cflags = cflags .. section_cflags
  -- A Native Dynamic host carries the loader and resolves loaded modules'
  -- symbols from itself, so it exports its runtime symbols.
  if opts.mode == "dynamic" then cflags = cflags .. " -DLNC_DYNAMIC=1" end
  -- The CLI enables the object cache for ordinary compiles (reusing the
  -- runtime objects across invocations) without the whole-artifact cache.
  local cache = (opts.cache or opts.cache_objects) and require("luanc.cache") or nil
  local cc_identity = cache and M.compiler_identity(cc) or nil
  if cache and not cc_identity then cache = nil end
  -- Both hashes read and hash the runtime text; only compute each when the
  -- build actually consumes it.  A Native Dynamic module (shared) carries
  -- no runtime objects and a load() chunk compiles without the object
  -- cache, so neither is needed there (the module's runtime signature is
  -- embedded by the emitter).
  local rtsig, hdrsig
  local function get_rtsig()
    if not rtsig then rtsig = runtime_signature(runtime) end
    return rtsig
  end
  local function get_hdrsig()
    if not hdrsig then hdrsig = header_signature(runtime) end
    return hdrsig
  end
  local objects = {}

  local function compile_object(keyparts, src, tag, extra)
    local obj = dir .. "/" .. tag .. ".o"
    local key
    if cache and keyparts then
      local t_key = profile.enabled() and profile.now() or nil
      key = cache.key(keyparts)
      if t_key then profile.record("cache_object_key", profile.now() - t_key) end
    end
    if key then
      local t_lookup = profile.enabled() and profile.now() or nil
      local hit = cache.lookup(key)
      if t_lookup then profile.record("cache_object_lookup", profile.now() - t_lookup) end
      -- Revalidate and stage the bytes before replacing an object path.  A
      -- concurrent writer can replace the cache entry after fetch's digest
      -- check, so a direct copy would reintroduce a check/use race here.
      if hit then
        local t_restore = profile.enabled() and profile.now() or nil
        local restored = cache.restore(hit, obj)
        if t_restore then profile.record("cache_object_restore", profile.now() - t_restore) end
        if restored then return obj end
      end
    end
    local cmd = string.format("%s %s %s %s -I%s -c %s -o %s", cc, opt, extra or "",
      cflags, shquote(runtime), shquote(src), shquote(obj))
    local ok, code = run(cmd, "cc")
    if not ok then
      error("C compilation failed (exit " .. tostring(code) .. ")\n  command: " .. cmd ..
        "\n  source kept at: " .. src, 0)
    end
    if key then
      local t_store = profile.enabled() and profile.now() or nil
      cache.store(key, obj)
      if t_store then profile.record("cache_object_store", profile.now() - t_store) end
    end
    return obj
  end

  if not opts.shared then
    local sig = get_rtsig()
    for _, name in ipairs(RUNTIME_SOURCES) do
      objects[#objects + 1] = compile_object(
        cache and { "luanc-runtime-object", name, sig, cc, cc_identity, opt, cflags } or nil,
        runtime .. "/" .. name, "rt_" .. name:gsub("%.c$", ""),
        runtime_sig_define(sig))
    end
  end
  -- Shared objects (Native Dynamic modules) are position independent and
  -- carry no runtime: the host already has the only copy.
  local extra = opts.shared and "-fPIC" or ""
  for i, u in ipairs(units) do
    local src = dir .. "/unit" .. (i - 1) .. ".c"
    write_file(src, u.code)
    objects[#objects + 1] = compile_object(
      cache and { "luanc-unit-object", u.code, get_hdrsig(), cc, cc_identity, opt, cflags, extra } or nil,
      src, "unit" .. (i - 1), extra)
  end
  if opts.raylib then
    -- Do not retain this object across third-party Raylib header/library
    -- changes; the core build cache has no portable dependency scanner for
    -- external headers.
    objects[#objects + 1] = compile_object(
      nil,
      runtime .. "/luanc_raylib.c", "luanc_raylib", "")
  end

  local quoted = {}
  for _, o in ipairs(objects) do quoted[#quoted + 1] = shquote(o) end
  for _, path in ipairs(native_inputs) do quoted[#quoted + 1] = shquote(path) end
  local link
  -- LUANC_DYNLINK=ld: link a dynamic module with the system linker
  -- directly, skipping the compiler driver and its startup files (a
  -- measured 25 ms per load on Linux).  cc remains the default and the
  -- portable path.
  local dynlinker = os.getenv("LUANC_DYNLINK")
  if opts.shared and dynlinker == "ld" and package.config:sub(1, 1) == "/" then
    link = string.format("ld -shared -Bsymbolic -z noexecstack -o %s %s -lm",
      shquote(output), table.concat(quoted, " "))
  elseif opts.shared then
    -- -Bsymbolic: the module's own references bind to its own definitions.
    -- Without it, ELF interposition resolves e.g. lnc_unit_0_init to the
    -- host executable's copy and the module's constant pools stay empty.
    link = string.format("%s %s %s -shared -Wl,-Bsymbolic -o %s %s -lm", cc, opt, cflags,
      shquote(output), table.concat(quoted, " "))
  else
    local export = (opts.mode == "dynamic" or #native_inputs > 0) and " -rdynamic" or ""
    link = string.format("%s %s %s%s%s -o %s %s -lm %s", cc, opt, cflags, export, section_ldflags,
      shquote(output), table.concat(quoted, " "),
      table.concat({ raylib_ldflags, native_ldflags }, " "))
  end
  -- Kept in the build directory (removed on success) so a failing link can
  -- be inspected exactly as it was executed.
  local lf = io.open(dir .. "/link.sh", "wb")
  if lf then lf:write(link, "\n") lf:close() end
  local ok, code = run(link, "link")
  if not ok then
    error("C link failed (exit " .. tostring(code) .. ")\n  command: " .. link, 0)
  end
  if not opts.keep then run("rm -rf " .. shquote(dir)) end
  return { stage = "exe", path = output, build_dir = opts.keep and dir or nil }
end

-- Compile generated C to a native executable.
-- opts: output (required), optimize (0..3), keep, cc, cflags, target
function M.build(code, opts)
  opts = opts or {}
  local emit = require("luanc.backend.c.emit")
  local runtime = emit.runtime_dir
  local dir = tempdir()
  mkdir(dir)
  local gen = dir .. "/gen.c"
  write_file(gen, code)

  local cc = opts.cc or os.getenv("CC") or "cc"
  local opt = OPT_FLAGS[opts.optimize or 1] or "-O1"
  local output = opts.output or "a.out"
  local native_inputs, native_ldflags = native_module_settings(opts)
  local cflags = opts.cflags or os.getenv("LUANC_CFLAGS")
  cflags = experimental_ir_flag(opts.mode, cflags or "", opts.experimental_ir_interpreter)
  cflags = (cflags or "") .. fastlib_package_flags(opts.fastlib_package)
  local raylib_cflags, raylib_ldflags = raylib_settings(opts)
  cflags = (cflags or "") .. raylib_cflags
  local section_cflags, section_ldflags = section_gc_settings(opts.mode, opts.shared)
  cflags = (cflags or "") .. section_cflags
  -- Native Dynamic host: loader compiled in, runtime symbols exported for
  -- loaded modules (see build_units).
  if opts.mode == "dynamic" then cflags = (cflags or "") .. " -DLNC_DYNAMIC=1" end
  local rtsig = runtime_signature(runtime)
  local parts = { cc, opt }
  if cflags then parts[#parts + 1] = cflags end
  parts[#parts + 1] = runtime_sig_define(rtsig)
  parts[#parts + 1] = "-I" .. shquote(runtime)
  parts[#parts + 1] = "-o " .. shquote(output)
  parts[#parts + 1] = shquote(gen)
  parts[#parts + 1] = shquote(runtime .. "/luanc_rt.c")
  parts[#parts + 1] = shquote(runtime .. "/luanc_lib.c")
  parts[#parts + 1] = shquote(runtime .. "/luanc_co.c")
  parts[#parts + 1] = shquote(runtime .. "/luanc_pattern.c")
  if opts.raylib then parts[#parts + 1] = shquote(runtime .. "/luanc_raylib.c") end
  for _, path in ipairs(native_inputs) do parts[#parts + 1] = shquote(path) end
  if section_ldflags ~= "" then parts[#parts + 1] = section_ldflags end
  parts[#parts + 1] = "-lm"
  if raylib_ldflags ~= "" then parts[#parts + 1] = raylib_ldflags end
  if native_ldflags ~= "" then parts[#parts + 1] = native_ldflags end
  if opts.mode == "dynamic" or #native_inputs > 0 then parts[#parts + 1] = "-rdynamic" end
  local cmd = table.concat(parts, " ")
  local ok, code2 = run(cmd)
  if not ok then
    error("C compilation failed (exit " .. tostring(code2) .. ")\n  command: " .. cmd ..
      "\n  generated C kept at: " .. gen, 0)
  end
  if not opts.keep then
    run("rm -rf " .. shquote(dir))
  end
  return { stage = "exe", path = output, build_dir = opts.keep and dir or nil }
end

return M
