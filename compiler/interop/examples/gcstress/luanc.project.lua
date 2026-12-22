-- LuaNC Native SDK: GC-stress regression for debug.getinfo.
--
-- AOT, no dynamic compilation: the program only uses the standard library.
return {
  name = "gcstress",
  main = "main.lua",
  output = "gcstress",
}
