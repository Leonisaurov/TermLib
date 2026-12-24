-- Stage-1 self-compilation check: the real LuaNC lexer as a native program.
-- Reads Lua source from stdin and prints one line per token; the output is
-- compared with the same driver run by the reference interpreter.
local lexer = require("luanc.frontend.lexer")
local src = io.read("*a")
local tokens = lexer.tokenize(src, "input.lua")
for _, t in ipairs(tokens) do
  local v = t.value
  if type(v) == "table" then v = v.text or v.value or "?" end
  print(t.tag, t.line, t.col, tostring(v))
end
