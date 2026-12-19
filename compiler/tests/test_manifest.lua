local H = require("harness")
local driver = require("luanc.driver")
local manifest = require("luanc.manifest")

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."

H.test("manifest: parses fields and defaults", function()
  local loader = loadstring or load
  local m = assert(manifest.parse("return { name = 'x' }", "proj/luanc.project.lua", loader))
  H.eq(m.main, "main.lua")
  H.eq(m.root, "proj")
  H.eq(m.output, "x")
  H.eq(m.dir, "proj")
  local m2 = assert(manifest.parse("return { main = 'run.lua', root = 'src' }", "p/m.lua", loader))
  H.eq(m2.root, "p/src")
end)

H.test("manifest: rejects invalid manifests", function()
  local loader = loadstring or load
  local m, err = manifest.parse("return 42", "m.lua", loader)
  H.ok(m == nil and err:find("manifest must return a table") ~= nil, "non-table manifest")
  m, err = manifest.parse("this is not lua", "m.lua", loader)
  H.ok(m == nil and err ~= nil, "syntax error manifest")
  m, err = manifest.parse("return {}", "m.lua")
  H.ok(m == nil and err:find("requires a Lua host") ~= nil, "no loader is reported")
end)

H.test("manifest: quoting is byte exact", function()
  local data = "a\0b\"\\\n\r\255z"
  local q = manifest.quote_bytes(data)
  local fn = assert((loadstring or load)("return " .. q))
  H.eq(fn(), data)
end)

H.test("manifest: project includes dynamic modules and assets", function()
  local result = driver.compile_manifest(here .. "/manifests/app/luanc.project.lua",
    { emit = "ir", cache = false, loader = loadstring or load })
  H.eq(result.stage, "ir")
  local names = {}
  for _, m in ipairs(result.ir.modules) do names[m.name] = true end
  H.ok(names.plugin_a, "dynamic module plugin_a included")
  H.ok(names.plugin_b, "dynamic module plugin_b included")
  H.ok(names.util, "statically required module included")
  H.ok(names["data.txt"], "asset module included")
end)

H.test("manifest: dynamic require is allowed with a manifest, rejected without", function()
  local src = 'local n = "plugin_a"\nreturn require(n)'
  local noread = function() return nil end
  H.fails(function()
    driver.compile_project(src, "@dyn.lua", { emit = "ir", read_module = noread })
  end, "dynamic require")
  local result = driver.compile_project(src, "@dyn.lua",
    { emit = "ir", read_module = noread, manifest = true })
  H.eq(result.stage, "ir")
end)

H.test("cache: keys are deterministic and content sensitive", function()
  local cache = require("luanc.cache")
  local a = cache.key({ "luanc", "1", "source A" })
  local b = cache.key({ "luanc", "1", "source A" })
  local c = cache.key({ "luanc", "1", "source B" })
  H.eq(a, b)
  H.ok(a ~= c, "different content must produce a different key")
end)
