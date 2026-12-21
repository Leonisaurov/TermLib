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

--- Effective backend for a target: the target override wins over the CLI.
function M.backend_for(target, opts)
  local name = (target and target.lua_backend) or (opts and opts.lua_backend) or "lua"
  return tostring(name)
end

--- True when the backend asked for is LuaNC.
function M.enabled(name)
  return name == "luanc"
end

--- Interpreter command for the non-LuaNC backends. "lua" is the interpreter
-- running LuaMake (kept exactly as before); "luajit" is resolved on PATH.
function M.interpreter_for(name)
  if name == "luajit" then
    local found = util.trim(util.exec_capture("command -v luajit 2>/dev/null") or "")
    if found == "" then error("LuaJIT not found on PATH (--lua-backend=luajit)", 0) end
    return found
  end
  return util.interpreter()
end

return M
