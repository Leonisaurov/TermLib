#!/usr/bin/env lua
-- Entry point: compiler/tools/luanc
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
-- A natively compiled CLI has no package.path (modules are compiled in).
if package and package.path then
  package.path = here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path
end

local cli = require("luanc.cli")
os.exit(cli.main(arg, { loader = loadstring or load }))
