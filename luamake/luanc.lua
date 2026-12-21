-- luamake: LuaNC backend detection and structured invocation.
--
-- LuaNC is one more Lua toolchain, never the default: LuaMake keeps using the
-- interpreter that runs it unless the user asks for the backend explicitly
-- (--lua-backend=luanc, or a target's set_lua_backend("luanc")).
--
-- The compiler is invoked as an argv list, never as one opaque path string:
-- `luanc run -O2 --root src -- app.lua "an argument with spaces"` is eight
-- tokens, and every token is quoted when the command is rendered for the
-- shell. This is the reason the LUA variable is not reused for LuaNC: LUA is
-- a single executable, `luanc run` is a program plus subcommand.

local util = require("luamake.util")

local M = {}

local detect_cache = {}

--- Version line of `luanc --version` ("luanc 0.1.0-alpha.1") -> version.
function M.parse_version(text)
  text = tostring(text or "")
  local version = text:match("luanc%s+([%w%.%-%+]+)")
  return version or (util.trim(text) ~= "" and util.trim(text) or "unknown")
end

--- Resolve the compiler: --luanc=PATH, then $LUANC, then `luanc` on PATH.
-- The version probe is part of the identity; a missing compiler is a clear
-- error, never a silent fallback to the interpreter.
function M.detect(opts)
  opts = opts or {}
  local requested = opts.luanc
  if requested == true or requested == nil then requested = os.getenv("LUANC") or "luanc" end
  requested = tostring(requested)
  if detect_cache[requested] then return detect_cache[requested] end
  local path = requested
  if path:find("[/\\]") then
    if not util.exists(path) then
      error("LuaNC not found: no executable at " .. path
        .. " (pass --luanc=PATH or set LUANC)", 0)
    end
  else
    local found = util.trim(util.exec_capture(
      "command -v " .. util.shell_quote(path) .. " 2>/dev/null") or "")
    if found == "" then
      error("LuaNC not found: '" .. requested .. "' is not on PATH"
        .. " (install it, pass --luanc=PATH or set LUANC); Lua and LuaJIT remain the default", 0)
    end
    path = found
  end
  local out = util.exec_capture(util.shell_quote(path) .. " --version 2>&1") or ""
  local ctx = {
    path = path,
    requested = requested,
    version = M.parse_version(out),
    version_output = util.trim(out),
  }
  detect_cache[requested] = ctx
  return ctx
end

--- Path-free compiler identity for cache keys: the same compiler installed
-- elsewhere is the same compiler.
function M.identity(ctx)
  return "luanc/" .. tostring(ctx.version or "unknown")
end

--- Structured argv for `luanc run`:
--   { <luanc>, "run", ["--aot=<mode>"], ["-O<n>"], ["--root", <dir>],
--     <file>, <args...> }
-- `file` and every argument stay separate tokens.
function M.argv_run(ctx, file, args, opts)
  opts = opts or {}
  local argv = { ctx.path, "run" }
  if opts.aot and opts.aot ~= "" then argv[#argv + 1] = "--aot=" .. tostring(opts.aot) end
  if opts.optimize and tostring(opts.optimize) ~= "" then
    local level = tostring(opts.optimize):gsub("^%-?O", "")
    if not level:match("^%d$") then
      error("--luanc-opt expects an optimization level (0, 1, 2)", 0)
    end
    argv[#argv + 1] = "-O" .. level
  end
  if opts.root and opts.root ~= "" then
    argv[#argv + 1] = "--root"
    argv[#argv + 1] = opts.root
  end
  argv[#argv + 1] = file
  for _, value in ipairs(args or {}) do argv[#argv + 1] = tostring(value) end
  return argv
end

--- Environment prefix for a luanc invocation: in dynamic mode the runtime
-- compiles chunks at run time with the same compiler, so its directory is put
-- on PATH instead of assuming the user's PATH already has it.
function M.env_prefix(ctx, opts)
  opts = opts or {}
  if opts.aot == "dynamic" then
    local dir = util.dirname(ctx.path)
    if dir and dir ~= "." then
      return "PATH=" .. util.shell_quote(dir) .. ":\"$PATH\" "
    end
  end
  return ""
end

--- Render an argv list as a shell command, quoting every token.
function M.command(argv)
  local parts = {}
  for _, value in ipairs(argv) do parts[#parts + 1] = util.shell_quote(value) end
  return table.concat(parts, " ")
end

--- Structured argv for `luanc build` of a generated manifest.
function M.argv_build(ctx, manifest)
  return { ctx.path, "build", manifest }
end

--- Write a LuaNC project manifest for a Lua target and return its path.
-- The manifest is the multi-root form: LuaNC resolves the target's require
-- graph statically against the project root and every include directory
-- (packages included), which `luanc run --root` cannot express (the CLI
-- accepts one root only).
function M.write_manifest(project, target, opts)
  opts = opts or {}
  local dir = project:path("build/.luanc")
  util.mkdir_p(dir)
  local name = tostring(target.name):gsub("[^%w_%-]", "_")
  local path = util.join(dir, name .. ".luanc.lua")
  local dir_abs = util.absolute(dir)
  local function rel(p)
    return util.relative(dir_abs, util.absolute(p))
  end
  local entry = target.entryfile or target.files[1]
  if not entry then error("target '" .. target.name .. "' has no Lua entry", 0) end
  local roots, seen = {}, {}
  local function add_root(r)
    r = util.absolute(r)
    if not seen[r] then seen[r] = true; roots[#roots + 1] = rel(r) end
  end
  add_root(project.rootdir)
  for _, d in ipairs(project.includedirs or {}) do add_root(project:path(d)) end
  for _, d in ipairs(target.includedirs or {}) do add_root(project:path(d)) end
  local output = util.absolute(project:path("build/.luanc/" .. name))
  local lines = {
    "return {",
    string.format("  name = %q,", tostring(target.name)),
    string.format("  main = %q,", rel(project:path(entry))),
    string.format("  root = %q,", roots[1]),
    "  roots = {",
  }
  for _, root in ipairs(roots) do lines[#lines + 1] = string.format("    %q,", root) end
  lines[#lines + 1] = "  },"
  if opts.optimize then
    local level = tostring(opts.optimize):gsub("^%-?O", "")
    if level:match("^%d$") then lines[#lines + 1] = "  optimize = " .. level .. "," end
  end
  if opts.aot and opts.aot ~= "" then
    lines[#lines + 1] = string.format("  mode = %q,", tostring(opts.aot))
  end
  lines[#lines + 1] = string.format("  output = %q,", output)
  lines[#lines + 1] = "}"
  util.write_file(path, table.concat(lines, "\n") .. "\n")
  return path, output
end

--- Effective backend for a target: the target override wins over the CLI.
function M.backend_for(target, opts)
  local name = (target and target.lua_backend) or (opts and opts.lua_backend) or "lua"
  return tostring(name)
end

--- True when the backend asked for is LuaNC.
function M.enabled(name)
  return name == "luanc"
end

--- Command prefix (quoted) that runs a Lua file for the non-LuaNC backends.
-- "lua" keeps the interpreter running LuaMake, or the native LuaMake itself
-- when there is none; "luajit" is resolved on PATH.
function M.runner_for(name)
  if name == "luajit" then
    local found = util.trim(util.exec_capture("command -v luajit 2>/dev/null") or "")
    if found == "" then error("LuaJIT not found on PATH (--lua-backend=luajit)", 0) end
    return util.shell_quote(found)
  end
  return util.lua_runner()
end

--- Interpreter path only (kept for callers that need one token).
function M.interpreter_for(name)
  if name == "luajit" then
    return util.trim(util.exec_capture("command -v luajit 2>/dev/null") or "") 
  end
  return util.interpreter()
end

return M
