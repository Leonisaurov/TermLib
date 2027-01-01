-- Command line interface for LuaNC.
local driver = require("luanc.driver")
local ast_dump = require("luanc.frontend.ast_dump")
local diagnostics = require("luanc.frontend.diagnostics")
local profile = require("luanc.profile")

local M = {}

local function usage()
  return table.concat({
    "luanc - Lua Native Compiler " .. driver.VERSION,
    "",
    "usage: luanc <command> [options] <file>",
    "",
    "commands:",
    "  compile   compile a Lua file",
    "  build     compile a project described by a manifest",
    "  run       compile (cached) and run a Lua file, then its arguments",
    "  prebuild-fastlib  build the matching Native Dynamic frontend into this user's cache",
    "  check     parse, resolve and verify without generating code",
    "  version   print the version",
    "  help      this message",
    "",
    "options for compile:",
    "  --emit=ast|ir|c|exe   output kind (default: exe)",
    "  --aot=strict|compat|bundle   compilation mode (default: strict)",
    "  -o, --output <path>   output path",
    "  --explain             report what stayed dynamic and why",
    "  --keep                keep intermediate files",
    "  --chunkname <name>    chunk name for messages (default: @input)",
    "  --message-style=detailed|reference  error message format (default detailed)",
    "  --load-chunk          compile a load() chunk: wraps the source as a function",
    "                        body and reports errors like the reference load()",
    "  --raylib              link the opt-in strict-AOT Raylib window bridge (-lraylib)",
    "  --native-module NAME=LIBRARY  link a strict-AOT LuaNC C module (repeatable)",
    "  --no-cache            do not reuse any cached artifact",
    "  -O0 | -O1 | -O2       optimization level (default -O1)",
    "",
    "examples:",
    "  luanc compile main.lua -o app",
    "  luanc compile main.lua --emit=c",
    "  luanc compile main.lua --emit=ir",
    "  luanc compile main.lua --aot=strict --explain",
    "  luanc build luanc.project.lua",
  }, "\n")
end

local function fail(message)
  io.stderr:write("luanc: " .. message .. "\n")
  os.exit(1)
end

local function read_file(path)
  local f, err = io.open(path, "rb")
  if not f then return nil, err end
  local data = f:read("*a")
  f:close()
  return data
end

local function parse_args(argv, start)
  local opts = { mode = "strict", emit = "exe", optimize = 1 }
  local input
  local i = start
  while i <= #argv do
    local a = argv[i]
    local key, val = a:match("^(%-%-[%w%-]+)=(.*)$")
    if key then
      if key == "--emit" then
        opts.emit = val
      elseif key == "--aot" then
        opts.mode = val
      elseif key == "--output" then
        opts.output = val
      elseif key == "--root" then
        opts.roots = opts.roots or {}
        opts.roots[#opts.roots + 1] = val
      elseif key == "--chunkname" then
        opts.chunkname = val
      elseif key == "--message-style" then
        opts.message_style = val
      elseif key == "--native-module" then
        local native_modules = require("luanc.native_modules")
        local module, err = native_modules.parse(val)
        if not module then return nil, "invalid --native-module: " .. err end
        opts.native_modules = opts.native_modules or {}
        opts.native_modules[#opts.native_modules + 1] = module
      else
        return nil, "unknown option '" .. key .. "'"
      end
    elseif a == "--emit" then
      opts.emit = argv[i + 1]; i = i + 1
    elseif a == "--aot" then
      opts.mode = argv[i + 1]; i = i + 1
    elseif a == "-o" or a == "--output" then
      opts.output = argv[i + 1]; i = i + 1
    elseif a == "--root" then
      opts.roots = opts.roots or {}
      opts.roots[#opts.roots + 1] = argv[i + 1]; i = i + 1
    elseif a == "--chunkname" then
      opts.chunkname = argv[i + 1]; i = i + 1
    elseif a == "--explain" then
      opts.explain = true
    elseif a == "--keep" then
      opts.keep = true
    elseif a == "--load-chunk" then
      opts.load_chunk = true
    elseif a == "--raylib" then
      opts.raylib = true
    elseif a == "--native-module" then
      i = i + 1
      if not argv[i] then return nil, "--native-module expects NAME=LIBRARY" end
      local module, err = require("luanc.native_modules").parse(argv[i])
      if not module then return nil, "invalid --native-module: " .. err end
      opts.native_modules = opts.native_modules or {}
      opts.native_modules[#opts.native_modules + 1] = module
    elseif a == "--no-cache" then
      opts.no_cache = true
    elseif a:match("^%-O%d$") then
      opts.optimize = tonumber(a:sub(3))
    elseif a == "--dump-ast" then
      opts.emit = "ast"
    elseif a == "--dump-ir" then
      opts.emit = "ir"
    elseif a:match("^%-%-") then
      return nil, "unknown option '" .. a .. "'"
    else
      if input then return nil, "more than one input file" end
      input = a
    end
    i = i + 1
  end
  if not input then return nil, "no input file" end
  opts.input = input
  return opts
end

local function dirname(path)
  return path:match("^(.*)[/\\][^/\\]*$") or "."
end


local function make_module_reader(roots)
  if type(roots) == "string" then roots = { roots } end
  return function(name)
    local rel = name:gsub("%.", "/")
    for _, root in ipairs(roots) do
      for _, path in ipairs({ root .. "/" .. rel .. ".lua", root .. "/" .. rel .. "/init.lua" }) do
        local src = read_file(path)
        if src then return src, "@" .. path end
      end
    end
    return nil
  end
end

local function shquote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- `luanc run` is the Lua toolchain entry: LuaMake (or any driver) can set
-- LUA=<luanc> and get a compiled-and-cached execution of a Lua file,
-- without an interpreter.  Everything after the file goes to the program.
local function parse_run_args(argv, start)
  -- Dynamic by default: `run` executes an arbitrary Lua script exactly as
  -- the interpreter would (load, dofile, modules from package.path).  The
  -- strict-mode guarantee belongs to compile/build; --aot=strict still
  -- selects it explicitly.
  local opts = { mode = "dynamic", optimize = 1, progargs = {} }
  local i, input = start, nil
  while i <= #argv do
    local a = argv[i]
    if input then
      opts.progargs[#opts.progargs + 1] = a
    elseif a:match("^%-%-aot=") then
      opts.mode = a:sub(7)
    elseif a == "--aot" then
      opts.mode = argv[i + 1]; i = i + 1
    elseif a == "--root" then
      opts.roots = opts.roots or {}
      opts.roots[#opts.roots + 1] = argv[i + 1]; i = i + 1
    elseif a:match("^%-O%d$") then
      opts.optimize = tonumber(a:sub(3))
    elseif a:match("^%-%-") then
      return nil, "unknown option '" .. a .. "'"
    else
      input = a
    end
    i = i + 1
  end
  if not input then return nil, "no input file" end
  opts.input = input
  return opts
end

local function run_program(opts)
  local source, err = read_file(opts.input)
  if not source then fail(err) end
  local okb, backend = pcall(require, "luanc.backend.c")
  if not okb then fail("the C backend is not available in this build") end
  local root = opts.roots or dirname(opts.input)
  local base = os.getenv("TMPDIR") or "/tmp"
  local key = require("luanc.cache").key({ "luanc-run", opts.input })
  local exe = base:gsub("/$", "") .. "/luanc-run-" .. key
  driver.compile_project(source, "@" .. opts.input, {
    emit = "exe", output = exe, optimize = opts.optimize, mode = opts.mode,
    experimental_ir_interpreter = opts.experimental_ir_interpreter,
    static_load = opts.static_load,
    read_module = make_module_reader(root), cache = true,
    backend = function(lowered, o) return backend.compile(lowered, o) end,
  })
  -- arg[0] is the script, like `lua script.lua` (the executable is a
  -- temporary artifact).  The child gets the compiler's own runtime
  -- directory and, when the CLI is a native executable, itself as the
  -- compiler for dynamic chunks.
  local envprefix = "LUANC_ARG0=" .. shquote(opts.input) ..
    " LUANC_RUNTIME_DIR=" .. shquote(require("luanc.backend.c.emit").runtime_dir) .. " "
  if opts.load_policy then envprefix = envprefix .. "LUANC_LOAD_POLICY=" ..
    shquote(opts.load_policy) .. " " end
  if not os.getenv("LUANC_BIN") then
    local self = arg and arg[0]
    local f = self and io.open(self, "rb")
    local magic
    if f then magic = f:read(4); f:close() end
    if magic == "\127ELF" then envprefix = envprefix .. "LUANC_BIN=" .. shquote(self) .. " " end
  end
  local cmd = envprefix .. shquote(exe)
  for _, a in ipairs(opts.progargs) do cmd = cmd .. " " .. shquote(a) end
  local ok, why, code = os.execute(cmd)
  if ok == true then return 0 end
  if type(ok) == "number" then return ok end
  if type(code) == "number" then return code end
  return 1
end

-- Package installers may run this once for the target user after installing
-- LuaNC.  It compiles a tiny Native Dynamic host and makes that host resolve
-- one source chunk through the ordinary loader.  The loader then builds (or
-- validates and reuses) the exact architecture/runtime/compiler/source keyed
-- fastlib in this user's normal private cache.  Keeping this on the normal
-- path avoids a second, subtly different cache-key implementation in an
-- installer script.  It is an opt-in install-time warmup, not a standalone
-- compiler bundle: the matching sources and C toolchain are still required
-- here, but not on later first application invocations after it succeeds.
local function prebuild_fastlib()
  local base = os.getenv("TMPDIR") or "/tmp"
  local path = base:gsub("/$", "") .. "/luanc-prebuild-fastlib-" ..
    tostring(os.time()) .. "-" .. tostring(math.random(1, 1000000000)) .. ".lua"
  local f, err = io.open(path, "wb")
  if not f then
    io.stderr:write("luanc: cannot create fastlib probe: " .. tostring(err) .. "\n")
    return 1
  end
  f:write([[local f, err = load("return true", "=@luanc-fastlib-prebuild", "t")
assert(f, err)
assert(f() == true)
]])
  f:close()
  local status = run_program({ input = path, optimize = 1, mode = "dynamic", progargs = {},
    experimental_ir_interpreter = true, static_load = false, load_policy = "interpreter" })
  os.remove(path)
  if status ~= 0 then
    io.stderr:write("luanc: Native Dynamic fastlib prebuild probe failed (exit " ..
      tostring(status) .. ")\n")
    return status
  end
  io.write("luanc: matching Native Dynamic fastlib is ready in the current user's private cache\n")
  return 0
end

-- The Native Dynamic loader compiles a `load` chunk: the source is compiled
-- as a function body (the entry convention of the C backend), but an error
-- must be reported against the original source in the reference's message
-- format (`chunkid:line: message near token`), so `--load-chunk` implies
-- the reference style.
local LOAD_PRE = "local _ENV = ... return function(...) "
local LOAD_POST = "\nend\n"

local function wrap_load(source)
  return LOAD_PRE .. source .. LOAD_POST
end

local run_source

local function run(opts)
  local source, err = read_file(opts.input)
  if not source then fail(err) end
  -- --chunkname overrides the default "@input file" (a Native Dynamic module
  -- passes the load() chunk name so error positions match the reference).
  local chunkname = opts.chunkname or ("@" .. opts.input)
  if opts.load_chunk then
    diagnostics.set_style("reference")
    local ok, cerr = pcall(run_source, wrap_load(source), opts, chunkname)
    if ok then return end
    -- The wrapper changes the token context of a lexical error (an
    -- unfinished string sees the wrapper's trailing lines): when the
    -- original has its own diagnostic, that one is the reference message.
    local ok2, err2 = pcall(driver.parse, source, chunkname)
    if not ok2 and diagnostics.is(err2) then error(err2, 0) end
    error(cerr, 0)
  end
  if opts.message_style == "reference" then diagnostics.set_style("reference") end
  return run_source(source, opts, chunkname)
end

function run_source(source, opts, chunkname)
  local emit = opts.emit
  require("luanc.native_modules").validate(opts.native_modules, opts.mode or "strict", emit, false)
  local root = opts.roots or dirname(opts.input)
  opts.read_module = make_module_reader(root)

  if emit == "ast" then
    local chunk = driver.parse(source, chunkname)
    local text = ast_dump.dump(chunk)
    if opts.output then
      local f = assert(io.open(opts.output, "wb")); f:write(text, "\n"); f:close()
    else
      io.write(text, "\n")
    end
    return
  end

  if emit == "ir" then
    local result = driver.compile_project(source, chunkname, {
      emit = "ir", mode = opts.mode, optimize = opts.optimize, read_module = opts.read_module,
    })
    local text = driver.dump_ir(result.ir)
    if opts.output then
      local f = assert(io.open(opts.output, "wb")); f:write(text, "\n"); f:close()
    else
      io.write(text, "\n")
    end
    for _, w in ipairs(result.warnings or {}) do io.stderr:write("warning: " .. w .. "\n") end
    if opts.explain then
      local explain = require("luanc.analysis.explain")
      io.write(explain.report(result.ir), "\n")
    end
    return
  end

  local ok, backend = pcall(require, "luanc.backend.c")
  if not ok then
    fail("the C backend is not available in this build")
  end
  -- Reuse compiled runtime objects across CLI invocations: every compile
  -- links the same runtime, and rebuilding it per file dominates the cost.
  -- A load() chunk is unique and keeps the cache off (the loader has its
  -- own module cache).
  opts.cache_objects = not opts.load_chunk and not opts.no_cache
  if opts.no_cache then opts.cache = false end
  if not opts.output then
    local name = opts.input:match("([^/\\]+)$") or opts.input
    name = name:gsub("%.lua$", "")
    opts.output = name
    if emit == "dynamic" then opts.output = name .. ".so" end
  end
  opts.backend = function(lowered, o) return backend.compile(lowered, o) end
  local result = driver.compile_project(source, chunkname, opts)
  if result.stage == "c" then
    local out = opts.output or "-"
    if out == "-" then
      io.write(result.code)
    else
      local f = assert(io.open(out, "wb")); f:write(result.code); f:close()
    end
  elseif result.stage == "exe" then
    io.stderr:write("luanc: wrote " .. result.path .. "\n")
  end
  if opts.explain then
    local explain = require("luanc.analysis.explain")
    io.write(explain.report(result.ir), "\n")
  end
end

-- `env` carries host capabilities the strict runtime does not have.  The
-- manifest loader is one: evaluating a manifest needs `load`, which a
-- native LuaNC executable does not provide (L-026), so the host entry
-- point injects it and a native CLI simply cannot build from manifests.
function M.main(argv, env)
  argv = argv or {}
  env = env or {}
  -- CPU time so far is interpreter startup plus loading this toolchain:
  -- the Native Dynamic profile separates it from the compile phases.
  profile.record("startup", profile.now())
  local cmd = argv[1] or "help"
  if cmd == "version" or cmd == "--version" then
    io.write("luanc " .. driver.VERSION .. " (native dynamic abi "
      .. require("luanc.backend.c.emit").DYNABI .. ")\n")
    return 0
  elseif cmd == "help" or cmd == "--help" or cmd == "-h" then
    io.write(usage(), "\n")
    return 0
  elseif cmd == "compile" or cmd == "check" then
    local opts, err = parse_args(argv, 2)
    if not opts then fail(err) end
    if cmd == "check" and opts.emit == "exe" then opts.emit = "ir" end
    local ok, cerr = pcall(run, opts)
    if not ok then
      if diagnostics.is(cerr) then
        -- The reference style is what load() returns: the bare message,
        -- with no compiler prefix.
        local prefix = diagnostics.style == "reference" and "" or "luanc: "
        io.stderr:write(prefix .. tostring(cerr) .. "\n")
        return 1
      end
      io.stderr:write("luanc: " .. tostring(cerr) .. "\n")
      return 1
    end
    return 0
  elseif cmd == "run" then
    local opts, err = parse_run_args(argv, 2)
    if not opts then fail(err) end
    local okr, code = pcall(run_program, opts)
    if not okr then
      io.stderr:write("luanc: " .. tostring(code) .. "\n")
      return 1
    end
    return code
  elseif cmd == "prebuild-fastlib" then
    if #argv > 1 then fail("prebuild-fastlib takes no arguments") end
    local ok, status = pcall(prebuild_fastlib)
    if not ok then
      io.stderr:write("luanc: fastlib prebuild failed: " .. tostring(status) .. "\n")
      return 1
    end
    return status
  elseif cmd == "build" then
    -- A manifest carries the project's own settings; explicit CLI
    -- options still win (they are the same as for compile).
    local margv = argv
    if not argv[2] then margv = { argv[1], "luanc.project.lua" } end
    local opts, err = parse_args(margv, 2)
    if not opts then fail(err) end
    opts.loader = env.loader
    opts.cache = not opts.no_cache
    opts.cache_objects = not opts.no_cache
    local ok, result = pcall(driver.compile_manifest, opts.input, opts)
    if not ok then
      io.stderr:write("luanc: " .. tostring(result) .. "\n")
      return 1
    end
    if result.stage == "exe" then
      io.stderr:write("luanc: wrote " .. result.path .. (result.cached and " (cached)" or "") .. "\n")
    elseif result.stage == "c" then
      io.write(result.code)
    end
    return 0
  end
  io.stderr:write(usage(), "\n")
  return 2
end

return M
