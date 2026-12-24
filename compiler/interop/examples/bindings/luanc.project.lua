-- Manifest of the declarative-binding example.  bindings.c is generated
-- from cmath.lua by compiler/interop/tools/bindgen.lua and checked in so the
-- example is reproducible without running the generator first.
return {
  name = "bindings",
  main = "main.lua",
  output = "bindings",
  interop = {
    modules = {
      {
        name = "cmath",
        open = "luaopen_cmath",
        sources = { "bindings.c" },
        include = { "." },
      },
    },
  },
}
