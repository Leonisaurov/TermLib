-- LuaNC Native SDK: authentic lume linked as plain Lua modules.
return {
  name = "lume",
  main = "main.lua",
  output = "lume_test",
  -- lume.dostring compiles a chunk at run time: Native Dynamic provides it.
  mode = "dynamic",
}
