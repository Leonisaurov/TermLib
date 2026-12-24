-- Declarative binding of libm functions, compiled ahead of time by
-- compiler/interop/tools/bindgen.lua.  No C declaration is parsed at run
-- time and libffi is not involved.
return {
  name = "cmath",
  headers = { "math.h" },
  library = { kind = "static", link = { "m" } },
  functions = {
    { name = "sqrt", args = { "double" }, ret = "double" },
    { name = "pow", args = { "double", "double" }, ret = "double" },
    { name = "fmod", args = { "double", "double" }, ret = "double" },
    { name = "hypot", args = { "double", "double" }, ret = "double" },
    { name = "ceil", args = { "double" }, ret = "double" },
    { name = "floor", args = { "double" }, ret = "double" },
  },
}
