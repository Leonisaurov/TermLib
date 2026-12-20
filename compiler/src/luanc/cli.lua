-- Command line interface for LuaNC.
local driver = require("luanc.driver")
local ast_dump = require("luanc.frontend.ast_dump")
local diagnostics = require("luanc.frontend.diagnostics")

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
        opts.root = val
      elseif key == "--chunkname" then
        opts.chunkname = val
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
      opts.root = argv[i + 1]; i = i + 1
    elseif a == "--chunkname" then
      opts.chunkname = argv[i + 1]; i = i + 1
    elseif a == "--explain" then
      opts.explain = true
    elseif a == "--keep" then
      opts.keep = true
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

local function make_module_reader(root)
  return function(name)
    local rel = name:gsub("%.", "/")
    local candidates = { root .. "/" .. rel .. ".lua", root .. "/" .. rel .. "/init.lua" }
    for _, path in ipairs(candidates) do
      local src = read_file(path)
      if src then return src, "@" .. path end
    end
    return nil
  end
end

local function run(opts)
  local source, err = read_file(opts.input)
  if not source then fail(err) end
  -- --chunkname overrides the default "@input file" (a Native Dynamic module
  -- passes the load() chunk name so error positions match the reference).
  local chunkname = opts.chunkname or ("@" .. opts.input)
  local emit = opts.emit
  local root = opts.root or dirname(opts.input)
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
  local cmd = argv[1] or "help"
  if cmd == "version" or cmd == "--version" then
    io.write("luanc " .. driver.VERSION .. "\n")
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
        io.stderr:write("luanc: " .. tostring(cerr) .. "\n")
        return 1
      end
      io.stderr:write("luanc: " .. tostring(cerr) .. "\n")
      return 1
    end
    return 0
  elseif cmd == "build" then
    local path = argv[2] or "luanc.project.lua"
    local ok, result = pcall(driver.compile_manifest, path, { loader = env.loader })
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
