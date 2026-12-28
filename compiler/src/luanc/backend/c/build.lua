-- Build orchestration for the C backend: writes the generated unit to a
-- temporary directory and invokes the C compiler.  The compiler is a
-- normal external toolchain (cc/gcc/clang); nothing is bundled.
local M = {}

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

-- The runtime knows its own content signature (see signature.lua): it is
-- compiled in, exported by dynamic modules and checked when one is loaded.
local function runtime_sig_define(sig)
  return "-DLNC_RUNTIME_SIG=" .. shquote('"' .. sig .. '"')
end

local function experimental_ir_flag(mode, cflags)
  if mode == "dynamic" and os.getenv("LUANC_EXPERIMENTAL_IR_INTERP") == "1" then
    return cflags .. " -DLNC_EXPERIMENTAL_IR_INTERP=1"
  end
  return cflags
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
  cflags = experimental_ir_flag(opts.mode, cflags)
  -- A Native Dynamic host carries the loader and resolves loaded modules'
  -- symbols from itself, so it exports its runtime symbols.
  if opts.mode == "dynamic" then cflags = cflags .. " -DLNC_DYNAMIC=1" end
  -- The CLI enables the object cache for ordinary compiles (reusing the
  -- runtime objects across invocations) without the whole-artifact cache.
  local cache = (opts.cache or opts.cache_objects) and require("luanc.cache") or nil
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
    local key = cache and cache.key(keyparts) or nil
    if key then
      local hit = cache.fetch(key, "object")
      if hit and copyfile(hit, obj) then return obj end
    end
    local cmd = string.format("%s %s %s %s -I%s -c %s -o %s", cc, opt, extra or "",
      cflags, shquote(runtime), shquote(src), shquote(obj))
    local ok, code = run(cmd, "cc")
    if not ok then
      error("C compilation failed (exit " .. tostring(code) .. ")\n  command: " .. cmd ..
        "\n  source kept at: " .. src, 0)
    end
    if key then cache.store(key, obj) end
    return obj
  end

  if not opts.shared then
    local sig = get_rtsig()
    for _, name in ipairs(RUNTIME_SOURCES) do
      objects[#objects + 1] = compile_object(
        cache and { "luanc-runtime-object", name, sig, cc, opt, cflags } or nil,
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
      cache and { "luanc-unit-object", u.code, get_hdrsig(), cc, opt, cflags, extra } or nil,
      src, "unit" .. (i - 1), extra)
  end

  local quoted = {}
  for _, o in ipairs(objects) do quoted[#quoted + 1] = shquote(o) end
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
    local export = opts.mode == "dynamic" and " -rdynamic" or ""
    link = string.format("%s %s %s%s -o %s %s -lm", cc, opt, cflags, export,
      shquote(output), table.concat(quoted, " "))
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
  local cflags = opts.cflags or os.getenv("LUANC_CFLAGS")
  cflags = experimental_ir_flag(opts.mode, cflags or "")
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
  parts[#parts + 1] = "-lm"
  if opts.mode == "dynamic" then parts[#parts + 1] = "-rdynamic" end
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
