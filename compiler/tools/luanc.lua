#!/usr/bin/env lua
-- Entry point: compiler/tools/luanc
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local cli = require("luanc.cli")
os.exit(cli.main(arg, { loader = loadstring or load }))
