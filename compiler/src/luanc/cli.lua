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
    "  package-fastlib  build a relocatable Native Dynamic app package (Linux, opt-in)",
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
    "  luanc package-fastlib bin/luamake --root . -o out/luamake-package",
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
    read_module = make_module_reader(root), cache = opts.cache ~= false,
    cache_objects = opts.cache ~= false,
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
  if opts.xdg_cache_home then envprefix = envprefix .. "XDG_CACHE_HOME=" ..
    shquote(opts.xdg_cache_home) .. " " end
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
local function prebuild_fastlib(xdg_cache_home)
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
    experimental_ir_interpreter = true, static_load = false, load_policy = "interpreter",
    xdg_cache_home = xdg_cache_home, cache = not xdg_cache_home })
  os.remove(path)
  if status ~= 0 then
    io.stderr:write("luanc: Native Dynamic fastlib prebuild probe failed (exit " ..
      tostring(status) .. ")\n")
    return status
  end
  if xdg_cache_home then
    local fastdir = xdg_cache_home:gsub("/$", "") .. "/luanc/fastlib"
    local p = assert(io.popen("find " .. shquote(fastdir) ..
      " -maxdepth 1 -type f -name 'fast-*.so' -print | LC_ALL=C sort", "r"))
    local artifact = p:read("*l")
    local second = p:read("*l")
    local ok, _, code = p:close()
    if not ok or (code ~= nil and code ~= 0) or not artifact or second then
      io.stderr:write("luanc: isolated fastlib build did not produce exactly one artifact\n")
      return 1
    end
    return 0, artifact
  end
  io.write("luanc: matching Native Dynamic fastlib is ready in the current user's private cache\n")
  return 0
end

local function command_status(ok, why, code)
  if ok == true or ok == 0 then return 0 end
  if type(code) == "number" then return code end
  if type(why) == "number" then return why end
  return 1
end

local function package_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function package_sha256(path)
  local p = assert(io.popen("sha256sum -- " .. package_quote(path), "r"))
  local line = p:read("*l") or ""
  local ok, why, code = p:close()
  if command_status(ok, why, code) ~= 0 then error("sha256sum failed for " .. path, 0) end
  return assert(line:match("^([%da-fA-F]+)"):lower())
end

local function package_tree_sha256(root, temporary)
  local output = assert(io.open(temporary, "wb"))
  local function names(dir)
    local p = assert(io.popen("find " .. package_quote(dir) ..
      " -mindepth 1 -maxdepth 1 -printf '%f\\0'", "r"))
    local raw = p:read("*a") or ""
    local ok, why, code = p:close()
    if command_status(ok, why, code) ~= 0 or (raw ~= "" and raw:sub(-1) ~= "\0") then
      error("cannot enumerate compiler source tree " .. dir, 0)
    end
    local out = {}
    for name in raw:gmatch("([^\0]*)\0") do out[#out + 1] = name end
    table.sort(out)
    return out
  end
  local function append(dir, children)
    children = children or names(dir)
    output:write("N", #children, ":")
    for _, name in ipairs(children) do
      local path = dir .. "/" .. name
      local qpath = package_quote(path)
      local ok_link, why_link, code_link = os.execute("test -L " .. qpath)
      if command_status(ok_link, why_link, code_link) == 0 then
        error("compiler source tree contains a symlink: " .. path, 0)
      end
      local ok_dir, why_dir, code_dir = os.execute("test -d " .. qpath)
      if command_status(ok_dir, why_dir, code_dir) == 0 then
        local descendants = names(path)
        output:write("D", #name, ":", name)
        append(path, descendants)
      else
        local ok_file, why_file, code_file = os.execute("test -f " .. qpath)
        if command_status(ok_file, why_file, code_file) ~= 0 then
          error("unsupported compiler source tree entry: " .. path, 0)
        end
        local f = assert(io.open(path, "rb"))
        local data = f:read("*a")
        local closed, closeerr = f:close()
        if not closed then error("cannot close compiler source file: " .. tostring(closeerr), 0) end
        output:write("F", #name, ":", name, #data, ":", data)
      end
    end
  end
  output:write("LUANC-SOURCE-TREE-2\0")
  append(root)
  local closed, closeerr = output:close()
  if not closed then error("cannot close source-tree digest input: " .. tostring(closeerr), 0) end
  return package_sha256(temporary)
end

local function package_absolute(path)
  local p = assert(io.popen("realpath -m -- " .. package_quote(path), "r"))
  local result = p:read("*l")
  local ok, why, code = p:close()
  if command_status(ok, why, code) ~= 0 or not result or result == "" then
    error("cannot resolve package path " .. path, 0)
  end
  return result
end

local function package_existing_absolute(path)
  local p = assert(io.popen("realpath -e -- " .. package_quote(path) .. " 2>/dev/null", "r"))
  local result = p:read("*l")
  local ok, why, code = p:close()
  if command_status(ok, why, code) ~= 0 or not result or result == "" then
    error("cannot resolve executable path " .. path, 0)
  end
  return result
end

local function package_compiler_executable(self_arg, temporary)
  local path = self_arg
  if not path:find("/", 1, true) then
    local p = assert(io.popen("command -v " .. package_quote(path) .. " 2>/dev/null", "r"))
    path = p:read("*l")
    local ok, why, code = p:close()
    if command_status(ok, why, code) ~= 0 or not path or path == "" then
      error("cannot resolve active LuaNC command through PATH", 0)
    end
  end
  path = package_existing_absolute(path)
  local f, ferr = io.open(path, "rb")
  if not f then error("cannot read active LuaNC executable: " .. tostring(ferr), 0) end
  local magic = f:read(4)
  local closed, closeerr = f:close()
  if not closed then error("cannot close active LuaNC executable: " .. tostring(closeerr), 0) end
  if magic ~= "\127ELF" then
    error("package-fastlib requires the native LuaNC executable; invoke compiled luanc", 0)
  end

  -- Hash the running image through procfs as well as the resolved argv[0]
  -- path.  This rejects PATH wrappers or a replaced executable whose bytes
  -- differ from the native process that is creating this package.
  local running, rerr = io.open("/proc/self/exe", "rb")
  if not running then error("cannot verify active LuaNC executable: " .. tostring(rerr), 0) end
  local bytes = running:read("*a")
  local running_closed, running_closeerr = running:close()
  if not running_closed then
    error("cannot close active LuaNC executable: " .. tostring(running_closeerr), 0)
  end
  local tmp, tmperr = io.open(temporary, "wb")
  if not tmp then error("cannot record active LuaNC executable: " .. tostring(tmperr), 0) end
  local wrote, writeerr = tmp:write(bytes)
  if not wrote then tmp:close(); error("cannot record active LuaNC executable: " .. tostring(writeerr), 0) end
  local tmpclosed, tmpcloseerr = tmp:close()
  if not tmpclosed then error("cannot close active LuaNC executable copy: " .. tostring(tmpcloseerr), 0) end
  local running_sha = package_sha256(temporary)
  os.remove(temporary)
  local path_sha = package_sha256(path)
  if running_sha ~= path_sha then
    error("active LuaNC command does not identify the running executable", 0)
  end
  return path, path_sha
end

local function package_write(path, data)
  local f, err = io.open(path, "wb")
  if not f then error("cannot create " .. path .. ": " .. tostring(err), 0) end
  local ok, writeerr = f:write(data)
  if not ok then f:close(); error("cannot write " .. path .. ": " .. tostring(writeerr), 0) end
  local closed, closeerr = f:close()
  if not closed then error("cannot close " .. path .. ": " .. tostring(closeerr), 0) end
end

local function package_elf_dependencies(path)
  local p = assert(io.popen("readelf -d " .. package_quote(path) .. " 2>&1", "r"))
  local output = p:read("*a") or ""
  local ok, why, code = p:close()
  if command_status(ok, why, code) ~= 0 then
    error("cannot inspect ELF dependencies for " .. path .. ": " .. output, 0)
  end
  local deps = {}
  for name in output:gmatch("Shared library: %[(.-)%]") do deps[#deps + 1] = name end
  table.sort(deps)
  return #deps > 0 and table.concat(deps, ", ") or "none (no DT_NEEDED entries)"
end

local function parse_package_args(argv)
  local input, output, roots = nil, nil, {}
  local i = 2
  while i <= #argv do
    local a = argv[i]
    if a == "-o" or a == "--output" then
      i = i + 1; output = argv[i]
      if not output then return nil, a .. " expects a directory" end
    elseif a:match("^%-%-output=") then
      output = a:sub(10)
    elseif a == "--root" then
      i = i + 1
      if not argv[i] then return nil, "--root expects a directory" end
      roots[#roots + 1] = argv[i]
    elseif a:match("^%-%-root=") then
      roots[#roots + 1] = a:sub(8)
    elseif a:match("^%-%-") then
      return nil, "unknown package-fastlib option '" .. a .. "'"
    else
      if input then return nil, "more than one input file" end
      input = a
    end
    i = i + 1
  end
  if not input then return nil, "package-fastlib needs an input Lua file" end
  if not output or output == "" then return nil, "package-fastlib needs -o <directory>" end
  return { input = input, output = output, roots = #roots > 0 and roots or dirname(input) }
end

local function package_fastlib(opts)
  local platform_pipe = assert(io.popen("uname -s; uname -m", "r"))
  local platform = platform_pipe:read("*l") or ""
  local machine = platform_pipe:read("*l") or ""
  local okp, whyp, codep = platform_pipe:close()
  if command_status(okp, whyp, codep) ~= 0 or platform ~= "Linux" then
    error("package-fastlib currently requires Linux sealed-memfd and /proc/self/fd support", 0)
  end
  local target = ({ x86_64 = "x64", aarch64 = "arm64", arm64 = "arm64" })[machine]
  if not target then error("unsupported package target architecture " .. machine, 0) end

  local original_link, link_why, link_code = os.execute("test -L " .. package_quote(opts.output))
  if command_status(original_link, link_why, link_code) == 0 then
    error("package output must not be a symlink: " .. opts.output, 0)
  end
  local output = package_absolute(opts.output)
  local output_q = package_quote(output)
  local exists, why_exists, code_exists = os.execute("test -e " .. output_q .. " || test -L " .. output_q)
  if command_status(exists, why_exists, code_exists) == 0 then
    error("package output already exists: " .. output, 0)
  end
  local parent = dirname(output)
  local mkdir_ok, mkdir_why, mkdir_code = os.execute("mkdir -p -- " .. package_quote(parent))
  if command_status(mkdir_ok, mkdir_why, mkdir_code) ~= 0 then error("cannot create package parent " .. parent, 0) end
  local stage = output .. ".tmp-" .. tostring(os.time()) .. "-" .. tostring(math.random(1, 1000000000))
  local stage_ok, stage_why, stage_code = os.execute("mkdir -m 700 -- " .. package_quote(stage))
  if command_status(stage_ok, stage_why, stage_code) ~= 0 then error("cannot create staging directory " .. stage, 0) end

  local ok_build, result = pcall(function()
    local self_arg = arg and arg[0]
    if not self_arg or self_arg == "" then error("cannot identify the active LuaNC executable", 0) end
    local compiler_path, compiler_sha = package_compiler_executable(
      self_arg, stage .. "/running-compiler.input")
    local build_c = require("luanc.backend.c.build")
    local cc = os.getenv("CC") or "cc"
    local cc_identity = build_c.compiler_identity(cc)
    if not cc_identity then error("C compiler identity is unavailable for " .. cc, 0) end

    local cache_home = stage .. "/build-cache"
    local cache_ok, cache_why, cache_code = os.execute("mkdir -m 700 -- " .. package_quote(cache_home))
    if command_status(cache_ok, cache_why, cache_code) ~= 0 then error("cannot create isolated fastlib cache", 0) end
    local prebuilt, fastlib_path = prebuild_fastlib(cache_home)
    if prebuilt ~= 0 or not fastlib_path then error("cannot build matching fastlib", 0) end

    local runtime = require("luanc.backend.c.emit").runtime_dir
    local source_root = package_absolute(runtime .. "/../../../..")
    local source_tree_sha = package_tree_sha256(source_root, stage .. "/source-tree.input")
    os.remove(stage .. "/source-tree.input")
    local publisher_source = source_root .. "/../tools/luanc_rename_noreplace.c"
    local runner_source = source_root .. "/../tools/luanc_package_run.c"
    local publisher_sha = package_sha256(publisher_source)
    local runner_sha = package_sha256(runner_source)
    local source_identity_path = stage .. "/source-identity.input"
    package_write(source_identity_path,
      "LUANC-PACKAGE-SOURCE-1\0" .. source_tree_sha .. "\0" .. publisher_sha .. "\0" .. runner_sha)
    local source_sha = package_sha256(source_identity_path)
    os.remove(source_identity_path)
    local compiler_id = compiler_sha:sub(1, 16)
    local source_id = source_sha:sub(1, 16)
    local cci_path = stage .. "/cc-identity.input"
    package_write(cci_path, cc_identity)
    local cc_identity_sha = "sha256:" .. package_sha256(cci_path)
    os.remove(cci_path)
    local frontend = source_root .. "/luanc/backend/" .. target .. "/fastlib.lua"
    local frontend_sha = package_sha256(frontend)
    local runtime_sig = require("luanc.backend.c.signature").runtime(runtime,
      require("luanc.backend.c.signature").SOURCES)
    local cache_key = fastlib_path:match("fast%-([%da-f]+)%.so$")
    if not cache_key or #cache_key ~= 16 then error("unexpected fastlib cache artifact name", 0) end
    local cflags = "-O2 -DLNC_DYNAMIC=1"
    local artifact_name = "fastlib.so"
    local artifact_path = stage .. "/" .. artifact_name
    local copy_ok, copy_why, copy_code = os.execute("cp -- " .. package_quote(fastlib_path) .. " " .. package_quote(artifact_path))
    if command_status(copy_ok, copy_why, copy_code) ~= 0 then error("cannot stage fastlib artifact", 0) end

    local fields = {
      { "format", "LUANC-FASTLIB-PACKAGE-1" },
      { "artifact", artifact_name },
      { "artifact_sha256", package_sha256(artifact_path) },
      { "cache_key", cache_key }, { "abi", require("luanc.backend.c.emit").DYNABI },
      { "runtime", runtime_sig }, { "target", target },
      { "source_sha256", source_sha }, { "source_id", source_id },
      { "compiler_sha256", compiler_sha }, { "compiler_id", compiler_id },
      { "cc_identity", cc_identity_sha }, { "cflags", cflags },
      { "frontend_sha256", frontend_sha },
    }
    local lines = {}
    for _, field in ipairs(fields) do
      if field[2]:find("[\r\n\0]") then error("package identity contains a line break or NUL: " .. field[1], 0) end
      lines[#lines + 1] = field[1] .. "=" .. field[2] .. "\n"
    end
    local manifest = table.concat(lines)
    local manifest_path = stage .. "/fastlib.manifest"
    package_write(manifest_path, manifest)
    local package_identity = {
      manifest_sha256 = package_sha256(manifest_path), cc_identity = cc_identity_sha,
      cflags = cflags, cache_key = cache_key, source_id = source_id,
      source_sha256 = source_sha, compiler_id = compiler_id,
      compiler_sha256 = compiler_sha, frontend_sha256 = frontend_sha,
    }
    local source, source_err = read_file(opts.input)
    if not source then error("cannot read " .. opts.input .. ": " .. tostring(source_err), 0) end
    local backend = require("luanc.backend.c")
    local root = opts.roots or dirname(opts.input)
    local app = driver.compile_project(source, "@" .. opts.input, {
      emit = "exe", output = stage .. "/app", optimize = 1, mode = "dynamic",
      experimental_ir_interpreter = true, static_load = false, cache = false,
      cache_objects = false, fastlib_package = package_identity,
      read_module = make_module_reader(root),
      backend = function(lowered, build_opts) return backend.compile(lowered, build_opts) end,
    })
    if app.stage ~= "exe" then error("package application did not build an executable", 0) end
    local run_path = stage .. "/run"
    local cc = os.getenv("CC") or "cc"
    local compile_runner = cc .. " -O2 " .. package_quote(runner_source) ..
      " -o " .. package_quote(run_path)
    local runner_ok, runner_why, runner_code = os.execute(compile_runner)
    if command_status(runner_ok, runner_why, runner_code) ~= 0 then
      error("cannot build package runner", 0)
    end
    local dependencies = table.concat({
      "ELF DT_NEEDED entries (readelf -d at package build time):",
      "app: " .. package_elf_dependencies(stage .. "/app"),
      "run: " .. package_elf_dependencies(run_path),
      "fastlib.so: " .. package_elf_dependencies(artifact_path), "",
      "Runtime also requires Linux sealed memfd support and /proc/self/fd.",
      "The app's target ELF loader/libc and the app dependencies above must be available.",
      "The package build uses readelf to record these direct shared-library dependencies.", "",
    }, "\n")
    package_write(stage .. "/DEPENDENCIES.txt", dependencies)
    package_write(stage .. "/README.txt", table.concat({
      "LuaNC Native Dynamic fastlib package", "",
      "Run ./run [application arguments]. This package defaults to the explicit interpreter load policy.",
      "Set LUANC_LOAD_POLICY=jit or native only when the corresponding runtime/compiler needs are available.",
      "The package contains app, fastlib.so, and a manifest pinned by app at build time.",
      "See DEPENDENCIES.txt for the direct app and fastlib.so ELF dependencies.",
      "Runtime also requires Linux memfd seals and /proc/self/fd.",
      "Package publication uses Linux renameat2(RENAME_NOREPLACE) and fails if the kernel does not support it.",
      "The manifest source identity includes compiler sources and the no-replace publisher; compiler identity is checked against the running native CLI.",
      "This is a companion DSO package, not a fully embedded single executable or a security sandbox.",
      "The package build itself requires the matching LuaNC source/runtime tree and a compatible C toolchain.", "",
    }, "\n"))
    local remove_ok, remove_why, remove_code = os.execute("rm -rf -- " .. package_quote(cache_home))
    if command_status(remove_ok, remove_why, remove_code) ~= 0 then error("cannot remove package build cache", 0) end
    return true
  end)

  if not ok_build then
    os.execute("rm -rf -- " .. package_quote(stage))
    error("fastlib package creation failed: " .. tostring(result), 0)
  end
  local publisher = stage .. ".publish"
  local publisher_source = package_absolute(require("luanc.backend.c.emit").runtime_dir ..
    "/../../../../../tools/luanc_rename_noreplace.c")
  local cc = os.getenv("CC") or "cc"
  local compile_publisher = cc .. " -O2 " .. package_quote(publisher_source) ..
    " -o " .. package_quote(publisher)
  local compiled, compile_why, compile_code = os.execute(compile_publisher)
  if command_status(compiled, compile_why, compile_code) ~= 0 then
    os.execute("rm -rf -- " .. package_quote(stage))
    os.remove(publisher)
    error("cannot build atomic no-replace publisher", 0)
  end
  local publish_status, publish_why, publish_code = os.execute(
    package_quote(publisher) .. " " .. package_quote(stage) .. " " .. package_quote(output))
  os.remove(publisher)
  if command_status(publish_status, publish_why, publish_code) ~= 0 then
    os.execute("rm -rf -- " .. package_quote(stage))
    error("cannot atomically publish package without replacement", 0)
  end
  io.write("luanc: created Native Dynamic fastlib package " .. output .. "\n")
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
    io.stderr:write("luanc: wrote " .. result.path .. (result.cached and " (cached)" or "") .. "\n")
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
  elseif cmd == "package-fastlib" then
    local opts, err = parse_package_args(argv)
    if not opts then fail(err) end
    local ok, status = pcall(package_fastlib, opts)
    if not ok then
      io.stderr:write("luanc: " .. tostring(status) .. "\n")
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
