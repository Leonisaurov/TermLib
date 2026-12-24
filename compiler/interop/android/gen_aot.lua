-- Generate the AOT C units for the Android prototype (two modules so the
-- multi-unit AOT entry lnc_aot_run is emitted with opts.embed).
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local work, out = arg[1], arg[2]
assert(work and out, "usage: gen_aot.lua <game dir> <out dir>")
package.path = here .. "/../../src/?.lua;" .. here .. "/../../src/?/init.lua;" .. package.path
local driver = require("luanc.driver")
local emit = require("luanc.backend.c.emit")

local function readfile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a"); f:close(); return s
end
local function read_module(name)
  local rel = name:gsub("%.", "/")
  for _, cand in ipairs({ work .. "/" .. rel .. ".lua", work .. "/" .. rel .. "/init.lua" }) do
    local src = readfile(cand)
    if src then return src, "@" .. rel .. ".lua" end
  end
  return nil
end
local main = assert(readfile(work .. "/main.lua"), "main.lua not found")
local result = driver.compile_project(main, "@main.lua", {
  mode = "strict", manifest = true, optimize = 1,
  read_module = read_module,
  backend = function(m) return { stage = "ir", ir = m } end,
})
local units = emit.units(result.ir, { embed = true })
assert(#units >= 2, "expected separate units for the multi-state AOT entry")
for i, u in ipairs(units) do
  local f = assert(io.open(string.format("%s/unit%d.c", out, i - 1), "wb"))
  f:write(u.code); f:close()
end
io.write(string.format("gen_aot: %d units\n", #units))
