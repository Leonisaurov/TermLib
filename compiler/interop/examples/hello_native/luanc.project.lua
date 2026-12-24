-- Manifest for the LuaNC Native SDK example: one C module linked into the
-- executable and preloaded as `hello`.
return {
  name = "hello_native",
  main = "main.lua",
  output = "hello_native",
  interop = {
    modules = {
      {
        name = "hello",
        open = "luaopen_hello",
        sources = { "hello.c" },
        include = { "." },
      },
    },
  },
}
