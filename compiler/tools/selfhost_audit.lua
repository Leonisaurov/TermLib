-- Self-compilation inventory (NC8, G2.5).
--
-- Parses every LuaNC source file with LuaNC's own frontend and records:
--   * global names and library fields it uses (string.find, io.open...);
--   * language constructs it relies on (goto, //, bitwise ops, <close>...).
-- Then it extracts the capabilities the native runtime actually provides
-- from the runtime sources (lnc_setglobal / lnc_setfunc / lnc_setfield /
-- lnc_newlib) and reports every used-but-missing name.  Because both
-- sides are derived from the sources, the report cannot go stale.
--
-- The compiler library (src/) must have no gaps for self-compilation;
-- tools/ and tests/ are reported separately because they may rely on the
-- host (directory listing, package.path) by design.
--
-- usage: lua5.4 compiler/tools/selfhost_audit.lua

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local root = here:gsub("/tools$", "")
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local parser = require("luanc.frontend.parser")
local resolver = require("luanc.semantic.resolve")
local ast = require("luanc.frontend.ast")

local function readfile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local d = f:read("*a")
  f:close()
  return d
end

local function list_sources(dir)
  local out = {}
  local p = io.popen('find "' .. dir .. '" -name "*.lua" 2>/dev/null | sort')
  if p then
    for line in p:lines() do out[#out + 1] = line end
    p:close()
  end
  return out
end

local function bump(t, key) t[key] = (t[key] or 0) + 1 end

local function inventory(files)
  local globals, fields, methods, constructs = {}, {}, {}, {}
  local lines = 0
  for _, path in ipairs(files) do
    local source = readfile(path)
    if source then
      lines = lines + select(2, source:gsub("\n", "\n"))
      local chunk = parser.parse(source, "@" .. path)
      resolver.resolve(chunk, "@" .. path)
      ast.walk(chunk, function(node)
        bump(constructs, node.kind)
        if node.kind == "Name" and node.binding and node.binding.kind == "global" then
          bump(globals, node.binding.name)
        elseif node.kind == "BinaryOp" or node.kind == "UnaryOp" then
          bump(constructs, node.kind .. " " .. tostring(node.op))
        elseif node.kind == "Index" or node.kind == "Field" then
          local obj, key = node.obj or node.value, node.key
          if obj and obj.kind == "Name" and obj.binding and obj.binding.kind == "global" then
            local fname = key and (key.kind == "String" and key.value or key.name) or nil
            if fname then bump(fields, obj.binding.name .. "." .. fname) end
          end
        elseif node.kind == "MethodCall" then
          bump(methods, node.method or "?")
        end
      end)
    end
  end
  return { files = files, globals = globals, fields = fields, methods = methods,
           constructs = constructs, lines = lines }
end

-- Capabilities of the native runtime, derived from its sources ---------

local libtext = (readfile(root .. "/src/luanc/backend/c/runtime/luanc_lib.c") or "")
  .. "\n" .. (readfile(root .. "/src/luanc/backend/c/runtime/luanc_co.c") or "")
local rttext = readfile(root .. "/src/luanc/backend/c/runtime/luanc_rt.c") or ""
local provided = {}
local libvar = {}
local function provide(name) provided[name] = true end
for var, name in libtext:gmatch("(%w+) = lnc_newlib%(S, \"([%w_]+)\"%)") do
  libvar[var] = name
  provide(name)
end
for name in libtext:gmatch("lnc_setglobal%(S, \"([%w_]+)\"") do provide(name) end
for name in libtext:gmatch("lnc_setfunc%(S, G, \"([%w_]+)\"") do provide(name) end
for var, fname in libtext:gmatch("lnc_setfunc%(S, (%w+), \"([%w_]+)\"") do
  local lib = libvar[var]
  if lib then provide(lib .. "." .. fname) end
end
for var, fname in libtext:gmatch("lnc_setlibfield%(S, (%w+), \"([%w_]+)\"") do
  local lib = libvar[var]
  if lib then provide(lib .. "." .. fname) end
end
-- `arg` is installed by lnc_setargs at startup
if rttext:find('"arg"') then provide("arg") end
-- method calls are satisfied by the string library (string metatable)
for k in pairs(provided) do
  local m = k:match("^string%.([%w_]+)$")
  if m then provided["method:" .. m] = true end
end

-- Report ---------------------------------------------------------------

local function sorted_keys(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys)
  return keys
end

local function gaps_of(inv)
  local gaps = {}
  for k in pairs(inv.globals) do if not provided[k] then gaps[#gaps + 1] = k end end
  for k in pairs(inv.fields) do if not provided[k] then gaps[#gaps + 1] = k end end
  for k in pairs(inv.methods) do
    if not provided["method:" .. k] and not provided["string." .. k] then gaps[#gaps + 1] = "method:" .. k end
  end
  table.sort(gaps)
  return gaps
end

local function report(title, inv, fatal)
  print("")
  print(string.format("%s: files=%d lines=%d", title, #inv.files, inv.lines))
  local function line(t, k, count)
    local mark = provided[k] and "ok" or "MISSING"
    print(string.format("  %-24s x%-4d %s", k, count, mark))
  end
  if next(inv.globals) then
    print("  globals:")
    for _, k in ipairs(sorted_keys(inv.globals)) do line(inv.globals, k, inv.globals[k]) end
  end
  if next(inv.fields) then
    print("  library fields:")
    for _, k in ipairs(sorted_keys(inv.fields)) do line(inv.fields, k, inv.fields[k]) end
  end
  if next(inv.methods) then
    print("  method calls:")
    for _, k in ipairs(sorted_keys(inv.methods)) do line(inv.methods, "method:" .. k, inv.methods[k]) end
  end
  local gaps = gaps_of(inv)
  if #gaps == 0 then
    print("  gaps: none - every used name is provided by the native runtime")
  else
    print("  gaps (" .. #gaps .. "): " .. table.concat(gaps, ", "))
  end
  if fatal and #gaps > 0 then return false end
  return true
end

print("LuaNC self-compilation inventory")
local src = inventory(list_sources(root .. "/src"))
local tools = {}
for _, dir in ipairs({ root .. "/tools", root .. "/tests", root .. "/benchmarks" }) do
  for _, f in ipairs(list_sources(dir)) do tools[#tools + 1] = f end
end
table.sort(tools)
local toolinv = inventory(tools)

local ok = report("compiler library (src/)", src, true)
report("tools, tests and benchmarks (host-only allowed)", toolinv, false)

print("")
local interesting = {}
for _, k in ipairs(sorted_keys(src.constructs)) do
  if k:find("^BinaryOp") or k:find("^UnaryOp") or k == "Goto" or k == "Label"
    or k == "MethodCall" or k == "Vararg" or k == "Paren" then
    interesting[#interesting + 1] = k .. " x" .. src.constructs[k]
  end
end
print("language constructs used by src/: " .. table.concat(interesting, ", "))
os.exit(ok and 0 or 1)
