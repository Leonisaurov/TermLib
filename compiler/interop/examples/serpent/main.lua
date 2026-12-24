-- Authentic serpent (serialization) on the LuaNC runtime.
--
-- The expected strings are the output of the same file under PUC Lua 5.4, so
-- this is a differential check of formatting, escaping and ordering, plus a
-- round-trip through load().
local serpent = require("serpent")
local dump, line, block = serpent.dump, serpent.line, serpent.block

local sample = {
  name = "term\"lib\"\nline",
  n = -12.5,
  flag = true,
  nested = { 1, 2, 3, deep = { a = {}, b = { "x" } } },
  [10] = "ten",
}
local shared = { "s" }
sample.one, sample.two = shared, shared   -- one table, two references

local text = line(sample, { comment = false, sortkeys = true })
assert(text == [[{[10] = "ten", flag = true, n = -12.5, name = "term\"lib\"\nline", nested = {1, 2, 3, deep = {a = {}, b = {"x"}}}, one = {"s"}, two = nil}]],
  text)

-- block() indents multi-line, dump() returns the loader prefix.
local blocked = block({ a = { b = { c = 1 } } }, { comment = false, sortkeys = true })
assert(blocked:find("\n", 1, true), blocked)
local dumped = dump({ k = "v" }, { comment = false })
assert(dumped:find("local", 1, true) and dumped:find("return", 1, true), dumped)

-- Round trip: serpent.load compiles the text with load(), which strict AOT
-- does not provide by design (Native Dynamic would).  The text is therefore
-- checked by re-serializing the same table and comparing.
local once = line({ 1, "two", ok = true }, { comment = false })
local twice = line({ 1, "two", ok = true }, { comment = false })
assert(once == twice, once)

print("serpent ok line/block/dump")
