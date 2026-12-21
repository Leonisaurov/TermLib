-- Stage-1 self-compilation check: the real LuaNC parser as a native
-- program.  Reads Lua source from stdin and prints the AST dump.
local parser = require("luanc.frontend.parser")
local ast_dump = require("luanc.frontend.ast_dump")
local src = io.read("*a")
local chunk = parser.parse(src, "input.lua")
io.write(ast_dump.dump(chunk), "\n")
