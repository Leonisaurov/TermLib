-- SDK self-test: one C module exercising the implemented C API.
return {
  name = "apitest",
  main = "main.lua",
  output = "apitest",
  interop = {
    modules = {
      {
        name = "apitest",
        open = "luaopen_apitest",
        sources = { "apitest.c" },
        include = { "." },
      },
    },
  },
}
