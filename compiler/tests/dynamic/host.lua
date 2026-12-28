local function run(s, ...)
  local f, e = load(s)
  if not f then return "err:" .. type(e) end
  return f(...)
end
-- globals and the heap are shared with the host
local g1 = "G = (G or 0) + 1; return G"
print(run(g1), G)
-- closures from a loaded chunk keep independent upvalues
local counter = run("local n = 0 return function() n = n + 1 return n end")
print(counter(), counter())
-- coroutines inside the loaded chunk
local co = "local co = coroutine.wrap(function() for i = 1, 3 do coroutine.yield(i) end end) return co() + co() + co()"
print(run(co))
-- varargs and multiple returns
print(run("return ...", 1, 2, 3))
-- errors inside the chunk are catchable
print(pcall(function() return run("error('boom')") end))
-- syntax errors give nil plus a message
local bad = "return +"
local f, msg = load(bad)
print(f == nil, type(msg))
-- the message is the reference's: chunkid:line: text near token
local function errmsg(s) local g, e = load(s); return e end
print(errmsg("x ="))
print(errmsg("local a = {4\n\n"))
print(errmsg("return 'alo"))
print(errmsg("for >> do end"))
print(errmsg("local x <const> = 1; x = 2"))
print(errmsg("a\1a = 1"))
-- the standard library is reachable through the shared globals
print(run("return string.rep('a' .. 'b', 3)"))
-- a chunk that creates and keeps tables (GC of dynamically loaded code)
print(run("local t = {} for i = 1, 1000 do t[i] = { i } end return #t"))
-- the same chunk twice shares the module but not the closures
local same = "return (function() local x = 0 return function() x = x + 1 return x end end)()"
local a, b = run(same), run(same)
print(a(), a(), b())
-- reader functions: the pieces are collected like the reference
local pieces = { "return ", "1 + ", "2" }
local ri = 0
print(load(function() ri = ri + 1 return pieces[ri] end)())
-- numbers are accepted as strings (lua_isstring in the reference)
local vals = { "return ", 42 }
local vi = 0
print(load(function() vi = vi + 1 return vals[vi] end)())
-- an empty reader is an empty chunk
print(load(function() return nil end)())
-- a non-string piece raises an error
print(pcall(function() return load(function() return {} end) end))
-- mode 'b' rejects a text reader
print(load(function() return "return 1" end, "=rd", "b"))
-- luaL_checklstring accepts a numeric mode by converting it to text.  A
-- text chunk with this numeric mode must be rejected using the converted
-- mode value, not loaded.
local number_mode, number_mode_error = load("return 7", "=numbermode", 719293847)
print("number mode", number_mode == nil, number_mode_error)
-- The mode conversion allocates while the reader's returned piece is only
-- in the C reader window; keep this live under the runtime's GC-stress mode.
local reader_source = "return " .. tostring(17)
local reader_done = false
local reader_mode, reader_mode_error = load(function()
  if reader_done then return nil end
  reader_done = true
  return reader_source:sub(1)
end, "=reader-numbermode", 719293847)
print("reader number mode", reader_mode == nil, reader_mode_error)
-- A non-literal source forces the run-time load() path: a leading '#' is
-- not a shebang there (the byte-by-byte literals check in the official
-- suite covers every character; this pins byte 35).
do
  local hash_src = "#=1"
  local hf, he = load(hash_src, "=hash")
  print("load hash", hf == nil, type(he) == "string")
  local bang_src = "#!/usr/bin/env lua\nreturn 1"
  local bf, be = load(bang_src, "=bang")
  print("load bang", bf == nil, type(be) == "string")
end
-- loadfile skips a leading '#' line; load does not (like the reference)
-- a fixed path: a random one would be a new chunk name every run and the
-- warm-cache check would recompile it
local spath = (os.getenv("TMPDIR") or "/tmp") .. "/luanc-host-shebang.lua"
local sf = assert(io.open(spath, "wb"))
assert(sf:write("#!/usr/bin/env lua\nreturn 40 + 2\n"))
assert(sf:close())
local file_mode, file_mode_error = loadfile(spath, 719293847)
print("file number mode", file_mode == nil, file_mode_error)
local shebang_chunk, shebang_error = loadfile(spath)
assert(shebang_chunk, shebang_error)
print(shebang_chunk())
print(load("#!/usr/bin/env lua\nreturn 1"))
print(os.remove(spath))
-- dofile of a missing file reports the open failure, never crashes
local okd, errd = pcall(dofile, "/nonexistent/luanc-missing.lua")
print(okd, tostring(errd):match("cannot open") ~= nil)
-- package.searchers is the table require walks (G9.4)
print(type(package.searchers), #package.searchers >= 2)
local saved_searchers = package.searchers
package.searchers = {}
local ok_searcher, err_searcher = pcall(require, "definitely_missing_module")
print(ok_searcher, (err_searcher or ""):match("not found") ~= nil)
package.searchers = saved_searchers
-- binary chunks: string.dump/load (LuaNC custom format) and a PUC 5.4
-- binary chunk translated to IR and compiled natively.
do
  local f = assert(load("return function(a,b) return a*b end"))()
  local d = assert(string.dump(f))
  local binary_mode, binary_mode_error = load(d, "=binary-numbermode", 719293847)
  print("binary number mode", binary_mode == nil, binary_mode_error)
  local g = assert(load(d))
  print("dump/load", g(6, 7))
  local stripped = assert(string.dump(f, true))
  local sg = assert(load(stripped))
  print("dump strip", sg(6, 7), debug.getinfo(sg, "S").source)
  -- malformed dumps of this runtime's own format are rejected as nil+string
  local bad = { d:sub(1, #d - 1), d:sub(1, 20), "X" .. d:sub(2),
    d:sub(1, 4) .. "\85" .. d:sub(6), "" }
  for i, b in ipairs(bad) do
    local g, e = load(b, "=bad" .. i, "b")
    print("badbin", i, g == nil, type(e) == "string")
  end
  -- environment replacement through a binary snapshot
  local ef = assert(load("return function() return X + 1 end"))()
  local ed = assert(string.dump(ef))
  local eg = assert(load(ed, "=envbin", "b", { X = 41 }))
  print("binenv", eg())
  -- stripped vararg snapshot keeps argument metadata
  local vf = assert(load("return function(...) return select('#', ...) end"))()
  local vg = assert(load(string.dump(vf, true), "=stripbin", "b"))
  print("stripvararg", vg(1, 2, 3), debug.getinfo(vg, "u").isvararg)
end
do
  local hex = "1b4c7561540019930d0a1a0a04080878560000000000000000000000287740018d3d7075635f6669787475726580800001048a510000004f0000008000000001811380c4000202000101008181008045010201460100014601010180810100008180818301000283cf000000c6800200c68001008080818082820100028589000000a20000012e000106c8000200c700010080810100008085000000000080818278808581826e830100018081826e8083808a010201000001000000008082856d616b65828a84616464858a81855f454e56"
  local bytes = hex:gsub("..", function(c) return string.char(tonumber(c, 16)) end)
  local f, e = load(bytes, "=puc_fixture")
  assert(f, e)
  print("puc bytecode", f())
end
-- A dynamically loaded source chunk is the main function itself (no
-- factory wrapper): its metadata and _ENV upvalue match the reference.
do
  local s = "return 1 + 2"
  local f = assert(load(s))
  local info = debug.getinfo(f, "S")
  local u = debug.getinfo(f, "u")
  local name, val = debug.getupvalue(f, 1)
  print("raw load", f(), info.source, info.linedefined, u.nups, u.nparams,
    u.isvararg, name, val == _G)
end
