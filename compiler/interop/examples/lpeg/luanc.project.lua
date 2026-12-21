-- LuaNC Native SDK: authentic LPeg 1.1.0 linked into the executable.
-- Dynamic mode is needed only for the test's one run-time `loadstring`.
return {
  name = "lpeg",
  main = "main.lua",
  output = "lpeg_test",
  mode = "dynamic",
  interop = {
    modules = {
      {
        name = "lpeg",
        open = "luaopen_lpeg",
        sources = {
          "../../vendor/lpeg/lpcap.c",
          "../../vendor/lpeg/lpcode.c",
          "../../vendor/lpeg/lpcset.c",
          "../../vendor/lpeg/lpprint.c",
          "../../vendor/lpeg/lptree.c",
          "../../vendor/lpeg/lpvm.c",
        },
        include = { "../../vendor/lpeg" },
      },
    },
  },
}
