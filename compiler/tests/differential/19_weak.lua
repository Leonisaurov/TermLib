-- Weak tables and ephemerons.  Values are created inside functions so a
-- collection after the return sees exactly the intended reachability
-- (dead register slots are not part of the language contract).
local wk = setmetatable({}, { __mode = "k" })
local wv = setmetatable({}, { __mode = "v" })
local wa = setmetatable({}, { __mode = "kv" })
local strong = {}

local function fill()
  local k = {}
  wk[k] = "kept while k lives"
  wv[1] = k
  local k2 = {}
  wa[k2] = strong
  strong[k2] = true
end
fill()
collectgarbage()
print("wk", next(wk) == nil)
print("wv", next(wv) == nil)
print("wa", next(wa) ~= nil) -- value is strongly reachable

-- keys that stay reachable keep their entries
local live = {}
wk[live] = 10
collectgarbage()
print("live", wk[live])
live = nil
collectgarbage()
print("gone", next(wk) == nil)

-- ephemeron: a value that references a reachable key stays
local keep = {}
local eph = setmetatable({}, { __mode = "k" })
local function fill_eph() eph[keep] = { ref = keep } end
fill_eph()
collectgarbage()
print("eph converged", eph[keep] ~= nil)

-- and disappears with its key
local eph2 = setmetatable({}, { __mode = "k" })
local function fill_eph2()
  local key = {}
  eph2[key] = { ref = key }
end
fill_eph2()
collectgarbage()
print("eph gone", next(eph2) == nil)

-- weak keys keep strong values while the key is alive
local wkv = setmetatable({}, { __mode = "k" })
local keeper = {}
local function fill_wkv() wkv[keeper] = { 1, 2 } end
fill_wkv()
collectgarbage()
print("weak key strong value", #wkv[keeper])

-- ephemeron chains converge: e2's key is only reachable through e1's value
local e1 = setmetatable({}, { __mode = "k" })
local e2 = setmetatable({}, { __mode = "k" })
local root = {}
local function fill_chain()
  local mid = {}
  e1[root] = mid
  e2[mid] = { tag = "leaf" }
end
fill_chain()
collectgarbage()
print("chained ephemeron", next(e2) ~= nil)

-- strings are not removed by weakness
local ws = setmetatable({}, { __mode = "v" })
ws[1] = "a string"
collectgarbage()
print("string kept", ws[1])

-- weak array values
local warr = setmetatable({}, { __mode = "v" })
local function fill_arr() warr[1] = {} end
fill_arr()
collectgarbage()
print("array cleared", warr[1] == nil)

-- numbers and booleans are never removed
local wnum = setmetatable({}, { __mode = "v" })
wnum[1] = 42
wnum[2] = true
collectgarbage()
print("numbers kept", wnum[1], wnum[2])

-- a cycle through a weak value is collected
local cyc = setmetatable({}, { __mode = "v" })
local function fill_cyc()
  local c = {}
  c.self = c
  cyc[1] = c
end
fill_cyc()
collectgarbage()
print("cycle cleared", cyc[1] == nil)

-- __mode is read at collection time
local mode = setmetatable({}, {})
local function fill_mode() mode[1] = {} end
fill_mode()
collectgarbage()
print("strong first", mode[1] ~= nil)
getmetatable(mode).__mode = "v"
collectgarbage()
print("weak after mode change", mode[1] == nil)

-- Ephemerons, one variant per line: a value is reachable only through a
-- reachable key.
local e1 = setmetatable({}, { __mode = "k" })
do local k = {}; e1[k] = {} end
collectgarbage()
print("eph single", next(e1) == nil)

local e2 = setmetatable({}, { __mode = "k" })
local kept = {}
e2[kept] = {}
collectgarbage()
print("eph kept key", next(e2) ~= nil)

local e3 = setmetatable({}, { __mode = "k" })
do local k1, k2 = {}, {}; e3[k1] = k2; e3[k2] = { k1 } end
collectgarbage()
print("eph cycle", next(e3) == nil)

local e4 = setmetatable({}, { __mode = "k" })
do local k1, k2 = {}, {}; e4[k1] = k2; e4[k2] = k1 end
collectgarbage()
print("eph pair", next(e4) == nil)

local e5 = setmetatable({}, { __mode = "k" })
do local k = {}; e5[k] = "value"; e5[k] = e5 end
collectgarbage()
print("eph self", next(e5) == nil)

-- weak modes: 'kv' clears values even when the key is an integer; 'k' keeps
-- a value whose integer key is alive (ephemeron); a dead table key clears
-- its entry in 'k' mode
local kv = { [1] = {} }
setmetatable(kv, { __mode = "kv" })
collectgarbage()
print("kv cleared", kv[1] == nil)
local k = { [1] = {} }
setmetatable(k, { __mode = "k" })
collectgarbage()
print("k kept", k[1] ~= nil)
local kk = { [{}] = 1 }
setmetatable(kk, { __mode = "k" })
collectgarbage()
print("k dead key", next(kk) == nil)
local v = { x = {} }
setmetatable(v, { __mode = "v" })
collectgarbage()
print("v cleared", v.x == nil)

-- closure.lua's pattern: a 'kv' entry whose value is only reachable from the
-- weak table must disappear at some collection (bounded here so a bug shows
-- as a printed false instead of a hang)
local wl = { [1] = {} }
setmetatable(wl, { __mode = "kv" })
local wn = 0
while wl[1] and wn < 100000 do
  local s = wn .. wn
  wn = wn + 1
end
print("weak loop alloc", wl[1] == nil, wn < 100000)

-- the same with explicit collections: separates "the collector never runs"
-- from "a collection does not clear the entry"
local wl2 = { [1] = {} }
setmetatable(wl2, { __mode = "kv" })
local wn2 = 0
while wl2[1] and wn2 < 100000 do
  wn2 = wn2 + 1
  local s = wn2 .. wn2
  if wn2 % 100 == 0 then collectgarbage() end
end
print("weak loop collect", wl2[1] == nil, wn2 < 100000)

-- a bare weak read as the loop condition: the value is the branch operand, so
-- it must be scrubbed before the body allocates or the entry never clears
-- (official closure.lua)
local wl3 = { [1] = {} }
setmetatable(wl3, { __mode = "kv" })
local wn3 = 0
while wl3[1] do
  wn3 = wn3 + 1
  local s = wn3 .. wn3
  if wn3 > 100000 then break end
end
print("weak loop bare", wl3[1] == nil, wn3 < 100000)
