-- LuaNC Native SDK: authentic LuaFileSystem (pinned in
-- compiler/interop/vendor/luafilesystem) linked into the executable.
return {
  name = "lfs",
  main = "main.lua",
  output = "lfs_test",
  interop = {
    modules = {
      {
        name = "lfs",
        open = "luaopen_lfs",
        sources = { "../../vendor/luafilesystem/src/lfs.c" },
        include = { "../../vendor/luafilesystem/src" },
      },
    },
  },
}
