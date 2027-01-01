-- Exercise whole-executable cache identity for the linked archive bytes.
local driver = require("luanc.driver")
local backend = require("luanc.backend.c")

local result = driver.compile_project(
  'local z=require("zchecksum"); print(z.origin .. ":" .. z.crc32("123456789"))',
  "@native-module-cache-test", {
    mode = "strict", emit = "exe", optimize = 1, cache = true,
    cache_objects = true, output = arg[2],
    native_modules = {{ name = "zchecksum", path = arg[1] }},
    backend = function(lowered, opts) return backend.compile(lowered, opts) end,
  })
print(result.cached and "NATIVE_C_MODULE_CACHE=hit" or "NATIVE_C_MODULE_CACHE=miss")
