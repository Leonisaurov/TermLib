-- LuaNC Native SDK - declarative C binding generator (I1.5 prototype).
--
-- Reads a Lua declaration table and emits plain C wrappers that use the
-- SDK.  Nothing is parsed or generated at run time: the output is compiled
-- ahead of time like any other native module.
--
-- Declaration:
--   return {
--     name = "cmath",                      -- module name (required)
--     open = "luaopen_cmath",              -- loader symbol (default derived)
--     headers = { "math.h" },              -- C headers to include
--     library = { link = { "m" } },         -- recorded for the manifest
--     functions = {
--       { name = "sqrt", args = { "double" }, ret = "double" },
--       { name = "strdup", args = { "const char *" }, ret = "char *",
--         owned = true },                  -- returned string freed after copy
--       { name = "open", args = { "const char *", "int" }, ret = "int",
--         err = true },                    -- nil, strerror(errno), errno on error
--     },
--   }
--
-- Supported prototype types: int, long, unsigned, size_t, int64_t, double,
-- float, bool, const char *, char *, void *.  Arrays, callbacks and owner-
-- ship transfer beyond `owned` returns are designed in DISTRIBUTION.md and
-- not generated yet.
--
-- usage: lua5.4 compiler/interop/tools/bindgen.lua <declaration.lua> [output.c]

local function ctype(t)
  return (t:gsub("%s+", " "))
end

local CHECK = {
  ["int"] = function(v) return string.format("(int)luaL_checkinteger(L, %d)", v) end,
  ["long"] = function(v) return string.format("(long)luaL_checkinteger(L, %d)", v) end,
  ["unsigned"] = function(v) return string.format("(unsigned)luaL_checkinteger(L, %d)", v) end,
  ["size_t"] = function(v) return string.format("(size_t)luaL_checkinteger(L, %d)", v) end,
  ["int64_t"] = function(v) return string.format("(int64_t)luaL_checkinteger(L, %d)", v) end,
  ["double"] = function(v) return string.format("(double)luaL_checknumber(L, %d)", v) end,
  ["float"] = function(v) return string.format("(float)luaL_checknumber(L, %d)", v) end,
  ["bool"] = function(v) return string.format("(bool)lua_toboolean(L, %d)", v) end,
  ["const char *"] = function(v) return string.format("luaL_checkstring(L, %d)", v) end,
  ["char *"] = function(v) return string.format("(char *)luaL_checkstring(L, %d)", v) end,
  ["void *"] = function(v) return string.format("lua_touserdata(L, %d)", v) end,
}

local PUSH = {
  ["int"] = function(e) return string.format("lua_pushinteger(L, (lua_Integer)(%s));", e), 1 end,
  ["long"] = function(e) return string.format("lua_pushinteger(L, (lua_Integer)(%s));", e), 1 end,
  ["unsigned"] = function(e) return string.format("lua_pushinteger(L, (lua_Integer)(%s));", e), 1 end,
  ["size_t"] = function(e) return string.format("lua_pushinteger(L, (lua_Integer)(%s));", e), 1 end,
  ["int64_t"] = function(e) return string.format("lua_pushinteger(L, (lua_Integer)(%s));", e), 1 end,
  ["double"] = function(e) return string.format("lua_pushnumber(L, (lua_Number)(%s));", e), 1 end,
  ["float"] = function(e) return string.format("lua_pushnumber(L, (lua_Number)(%s));", e), 1 end,
  ["bool"] = function(e) return string.format("lua_pushboolean(L, (%s) ? 1 : 0);", e), 1 end,
  ["const char *"] = function(e)
    return string.format("if ((%s) == NULL) lua_pushnil(L); else lua_pushstring(L, (%s));", e, e), 1
  end,
  ["void *"] = function(e) return string.format("lua_pushlightuserdata(L, (void *)(%s));", e), 1 end,
}

local function open_symbol(decl)
  if decl.open then return decl.open end
  return "luaopen_" .. tostring(decl.name):gsub("[%.%-]", "_")
end

local function emit_function(fn)
  local out = {}
  local cname = fn.cname or fn.name
  local lname = fn.lua or fn.name
  local args = fn.args or {}
  local checks = {}
  for i, a in ipairs(args) do
    local t = ctype(a)
    local f = CHECK[t]
    if not f then error("bindgen: unsupported argument type '" .. t .. "'", 0) end
    checks[#checks + 1] = "  " .. t .. " a" .. i .. " = " .. f(i) .. ";"
  end
  out[#out + 1] = string.format("static int lnc_bind_%s(lua_State *L) {", lname)
  for _, c in ipairs(checks) do out[#out + 1] = c end
  local callargs = {}
  for i = 1, #args do callargs[#callargs + 1] = "a" .. i end
  local call = string.format("%s(%s)", cname, table.concat(callargs, ", "))
  local ret = ctype(fn.ret or "void")
  if ret == "void" then
    out[#out + 1] = "  " .. call .. ";"
    out[#out + 1] = "  return 0;"
  elseif fn.err then
    out[#out + 1] = "  int rc = " .. call .. ";"
    out[#out + 1] = "  if (rc != 0) {"
    out[#out + 1] = "    lua_pushnil(L);"
    out[#out + 1] = "    lua_pushstring(L, strerror(errno));"
    out[#out + 1] = "    lua_pushinteger(L, errno);"
    out[#out + 1] = "    return 3;"
    out[#out + 1] = "  }"
    out[#out + 1] = "  lua_pushboolean(L, 1);"
    out[#out + 1] = "  return 1;"
  elseif ret == "char *" and fn.owned then
    out[#out + 1] = "  char *r = " .. call .. ";"
    out[#out + 1] = "  if (r == NULL) { lua_pushnil(L); return 1; }"
    out[#out + 1] = "  lua_pushstring(L, r);"
    out[#out + 1] = "  free(r);"
    out[#out + 1] = "  return 1;"
  else
    local f = PUSH[ret]
    if not f then error("bindgen: unsupported return type '" .. ret .. "'", 0) end
    out[#out + 1] = "  " .. ret .. " r = " .. call .. ";"
    local code, n = f("r")
    out[#out + 1] = "  " .. code
    out[#out + 1] = "  return " .. n .. ";"
  end
  out[#out + 1] = "}"
  return table.concat(out, "\n")
end

local function generate(decl)
  local out = {}
  out[#out + 1] = "/* Generated by compiler/interop/tools/bindgen.lua - do not edit. */"
  out[#out + 1] = '#include "luanc/lnc.h"'
  out[#out + 1] = '#include "luanc/lnc_aux.h"'
  out[#out + 1] = "#include <errno.h>"
  out[#out + 1] = "#include <stdlib.h>"
  out[#out + 1] = "#include <string.h>"
  for _, h in ipairs(decl.headers or {}) do
    out[#out + 1] = "#include <" .. h .. ">"
  end
  out[#out + 1] = ""
  local regs = {}
  for _, fn in ipairs(decl.functions or {}) do
    out[#out + 1] = emit_function(fn)
    out[#out + 1] = ""
    regs[#regs + 1] = string.format('  { "%s", lnc_bind_%s },', fn.lua or fn.name, fn.lua or fn.name)
  end
  out[#out + 1] = "static const luaL_Reg lnc_bind_funcs[] = {"
  for _, r in ipairs(regs) do out[#out + 1] = r end
  out[#out + 1] = "  { NULL, NULL }"
  out[#out + 1] = "};"
  out[#out + 1] = ""
  out[#out + 1] = string.format("int %s(lua_State *L) {", open_symbol(decl))
  out[#out + 1] = "  luaL_newlib(L, lnc_bind_funcs);"
  out[#out + 1] = "  return 1;"
  out[#out + 1] = "}"
  return table.concat(out, "\n") .. "\n"
end

-- CLI ------------------------------------------------------------------
if arg and arg[0] and arg[0]:match("bindgen%.lua$") then
  local input = arg[1]
  if not input then
    io.stderr:write("usage: bindgen.lua <declaration.lua> [output.c]\n")
    os.exit(1)
  end
  local chunk = assert(loadfile(input))
  local decl = chunk()
  local code = generate(decl)
  local output = arg[2]
  if output then
    local f = assert(io.open(output, "wb"))
    f:write(code)
    f:close()
    io.stderr:write("bindgen: wrote " .. output .. "\n")
  else
    io.write(code)
  end
end

return { generate = generate }
