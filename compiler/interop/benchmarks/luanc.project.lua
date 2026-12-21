return {
  name = "bench",
  main = "main.lua",
  output = "bench",
  interop = {
    modules = {
      { name = "bench", open = "luaopen_bench", sources = { "bench.c" }, include = { "." } },
    },
  },
}
