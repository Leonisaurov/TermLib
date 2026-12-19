-- Public library entry point: require("luanc")
--
-- The compiler is a normal Lua library: it can be embedded in luamake,
-- TermLib Studio or any other build system without TermLib present.
-- The CLI (luanc.cli) is only one consumer.
local driver = require("luanc.driver")

local M = {}

M.version = driver.VERSION
M.modes = { "strict", "compat", "bundle" }

-- Compile Lua source text.  See luanc/driver.lua for the options
-- (emit = "ast" | "resolved" | "ir" | "c" | "exe", mode, output, ...).
-- For "c"/"exe" pass a backend, usually luanc.backend.c.compile.
function M.compile_string(source, chunkname, opts)
  return driver.compile_string(source, chunkname, opts)
end

function M.compile_file(path, opts)
  return driver.compile_file(path, opts)
end

function M.dump_ir(lowered)
  return driver.dump_ir(lowered)
end

return M
