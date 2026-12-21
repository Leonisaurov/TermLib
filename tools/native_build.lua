-- Build the native LuaNC CLI and LuaMake for the G10 tools.
--
-- Shared by tools/g10_native_contract.lua, tools/g10_native_apps.lua and the
-- native distribution in tools/dist.lua. The binaries are compiled with the
-- LuaNC sources of this checkout; the CLI first (the dynamic runtime invokes
-- a compiler at run time), then LuaMake in dynamic mode (it loads xmake.lua
-- and its modules at run time).

local M = {}

local function find_root(script)
  local here = (script or ""):match("^(.*)[/\\][^/\\]*$") or "."
  local pwd = io.popen("pwd"):read("*l")
  if not here:match("^/") then here = (pwd or ".") .. "/" .. here end
  local root = here:gsub("[/\\]tools$", "")
  if root == here then root = "." end
  return root, here
end

--- Build (or rebuild) both native binaries.
-- opts: { root = <repo root>, quiet = bool }
-- Returns { root, outdir, cli, luamake, runtime }.
function M.build(opts)
  opts = opts or {}
  local root, here = find_root(opts.script or (arg and arg[0]))
  if opts.root then root = opts.root end
  package.path = here .. "/?.lua;" .. root .. "/compiler/src/?.lua;"
    .. root .. "/compiler/src/?/init.lua;" .. root .. "/compiler/tests/?.lua;" .. package.path

  local driver = require("luanc.driver")
  local backend = require("luanc.backend.c")
  local T = require("support")
  local srcdir = root .. "/compiler/src"
  local runtime = srcdir .. "/luanc/backend/c/runtime"
  -- The runtime directory is normally found relative to the running script
  -- (arg[0]); these tools live in tools/, so state it explicitly.
  require("luanc.backend.c.emit").runtime_dir = runtime
  local outdir = root .. "/build/native"
  assert(T.run("mkdir -p " .. T.shquote(outdir)), "cannot create " .. outdir)

  local function read_module(name)
    local rel = name:gsub("%.", "/")
    for _, cand in ipairs({
      root .. "/" .. rel .. ".lua",
      root .. "/" .. rel .. "/init.lua",
      srcdir .. "/" .. rel .. ".lua",
      srcdir .. "/" .. rel .. "/init.lua",
    }) do
      local src = T.readfile(cand)
      if src then return src, "@" .. cand end
    end
    return nil
  end

  local function build(source, chunkname, output, mode)
    local result = driver.compile_project(source, chunkname, {
      emit = "exe", output = output, optimize = 1, mode = mode,
      read_module = read_module,
      backend = function(lowered, o) return backend.compile(lowered, o) end,
    })
    assert(result.stage == "exe", "LuaNC did not produce an executable for " .. chunkname)
    return result
  end

  local ecli = outdir .. "/luanc-native"
  local cli_source = assert(T.readfile(root .. "/compiler/tools/luanc.lua"))
  if not opts.quiet then print("building native LuaNC CLI ...") end
  local started = os.time()
  build(cli_source, "@" .. root .. "/compiler/tools/luanc.lua", ecli, "dynamic")
  if not opts.quiet then
    print(string.format("native CLI: %s (%d s)", ecli, os.time() - started))
  end

  local hostsrc = string.format([[
-- Locate the tree that holds the LuaMake sources next to this executable:
-- in the checkout it is <repo>/build/native/luamake-native, installed it is
-- <prefix>/bin/luamake. The compiled modules do not need the path, but the
-- package install driver (a separate script) does.
local function find_root(start)
  local dir = start
  for _ = 1, 5 do
    local f = io.open(dir .. "/luamake/package.lua", "rb")
    if f then f:close(); return dir end
    dir = dir:match("^(.*)[/\\][^/\\]*$") or "."
  end
  return start
end
local self = (arg and arg[0]) or ""
local root = find_root(self:match("^(.*)[/\\][^/\\]*$") or ".")
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. (package.path or "")
local ok, err = pcall(function() return require("luamake.init").run(arg) end)
if not ok then io.stderr:write("luamake: ", tostring(err), "\n"); os.exit(1) end
]])
  local host = outdir .. "/luamake_host.lua"
  T.writefile(host, hostsrc)
  local native = outdir .. "/luamake-native"
  if not opts.quiet then print("building native LuaMake with LuaNC (dynamic mode, -O1) ...") end
  started = os.time()
  build(hostsrc, "@" .. host, native, "dynamic")
  if not opts.quiet then
    print(string.format("native LuaMake: %s (%d s)", native, os.time() - started))
  end

  return { root = root, outdir = outdir, cli = ecli, luamake = native, runtime = runtime }
end

return M
