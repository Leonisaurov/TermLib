-- The smallest end-to-end example: compile with
--   lua compiler/tools/luanc.lua compile compiler/examples/hello.lua -o /tmp/hello
local name = "LuaNC"
local function greet(who)
  return "hello, " .. who
end
print(greet(name))
