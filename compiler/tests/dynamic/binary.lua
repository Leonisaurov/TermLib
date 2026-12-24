-- Binary chunk compatibility host: run under the reference interpreter and
-- under Native Dynamic with the same PUC-generated fixture file.  Every
-- printed line is deterministic and compared between the two.
local path = os.getenv("LUANC_BINARY_FIXTURE")
assert(path, "LUANC_BINARY_FIXTURE is not set")
local f = assert(io.open(path, "rb"))
local raw = f:read("*a")
f:close()

local pos = 1
local records = {}
while true do
  local n = assert(string.unpack("<I4", raw, pos))
  pos = pos + 4
  if n == 0 then break end
  records[#records + 1] = raw:sub(pos, pos + n - 1)
  pos = pos + n
end

local function val(v)
  if type(v) == "string" then return string.format("%q", v) end
  if type(v) == "number" then
    if v ~= v then return "nan" end
    if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%d", v) end
    return string.format("%.6g", v)
  end
  if type(v) == "table" then return "table" end
  if type(v) == "function" then return "function" end
  return tostring(v)
end
local function show(tag, ...)
  local parts = { tag }
  for i = 1, select("#", ...) do parts[#parts + 1] = val((select(i, ...))) end
  print(table.concat(parts, "|"))
end
local blobs = {}
local order = {
  "constants", "closure", "env", "vararg", "nested", "table",
  "strip", "error", "upvalue",
}
for i, name in ipairs(order) do blobs[name] = records[i] end
local function loadbin(name, data, env)
  if env ~= nil then
    return load(data or blobs[name], "@bin_" .. name, "b", env)
  end
  return load(data or blobs[name], "@bin_" .. name, "b")
end
local function run(name, args, env)
  local fn, err = loadbin(name, nil, env)
  if not fn then show(name, "loaderr", type(err)); return end
  local r = table.pack(pcall(fn, table.unpack(args or {})))
  show(name, r[1], table.unpack(r, 2, r.n))
end

run("constants", {})
run("closure", { 5 })
run("env", {}, { X = 30, Y = 12 })
run("vararg", { 10, 20, 30 })
run("nested", {})
run("table", {})
local stay = assert(loadbin("strip", blobs["strip"]))
show("strip", stay(6, 7))
run("error", { 21 })
run("error", { -3 })
local upfn = assert(loadbin("upvalue", blobs["upvalue"]))
local closure = upfn()
local returned = closure(2)
show("upvalue", returned, closure(3))

-- Metadata: source and line information (stripped vs not).
do
  local plain = assert(loadbin("env", blobs["env"]))
  local info = debug.getinfo(plain, "S")
  local nu = debug.getinfo(plain, "u")
  local uvname = debug.getupvalue(plain, 1)
  show("plainmeta", info.source, info.linedefined, info.lastlinedefined,
    nu.nparams, nu.isvararg, nu.nups, uvname)
  local strip = assert(loadbin("strip", blobs["strip"]))
  local si = debug.getinfo(strip, "S")
  local su = debug.getinfo(strip, "u")
  show("stripmeta", si.source, si.linedefined, si.lastlinedefined,
    su.nparams, su.isvararg, su.nups)
end

-- Mode and reader semantics.
do
  local constants = blobs["constants"]
  local p = load(constants, "=b", "t") -- binary chunk refused in text mode
  show("mode_t_binary", p == nil)
  local text = load("return 1", "=t", "b") -- text refused in binary mode
  show("mode_b_text", text == nil)
  local pieces = {}
  for i = 1, #constants, 7 do pieces[#pieces + 1] = constants:sub(i, i + 6) end
  local pi = 0
  local rf, rerr = load(function()
    pi = pi + 1
    return pieces[pi]
  end, "=reader", "b")
  if rf then show("reader_binary", rf()) else show("reader_binary", "loaderr", type(rerr)) end
end

-- Malformed inputs are rejected with a controlled error (no crash).
do
  local constants = blobs["constants"]
  local cases = {
    { "truncated", constants:sub(1, math.floor(#constants / 2)) },
    { "badmagic", "X" .. constants:sub(2) },
    { "version", constants:sub(1, 4) .. "\85" .. constants:sub(6) },
    { "empty", "" },
    { "headeronly", constants:sub(1, 31) },
  }
  for _, c in ipairs(cases) do
    local ok, fn = pcall(load, c[2], "=bad", "b")
    if not ok then
      show("bad_" .. c[1], false, "pcallerr")
    else
      show("bad_" .. c[1], fn == nil, type(select(2, load(c[2], "=bad", "b"))))
    end
  end
end

-- A LuaNC (or reference) dump of a loaded closure round-trips through
-- string.dump/load.  Each runtime uses its own binary format; the observable
-- behaviour is compared.
do
  local fn = assert(load("return function(a, b) return a + b * 2 end"))()
  local d = string.dump(fn)
  local g = assert(load(d, "=rt", "b"))
  show("selfdump", g(20, 11))
  local gs = assert(load(string.dump(fn, true), "=rt", "b"))
  show("selfdump_strip", gs(20, 11))
end
