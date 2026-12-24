-- C++ interop self-test: a native module written in C++.
return {
  name = "cpptest",
  main = "main.lua",
  output = "cpptest",
  interop = {
    modules = {
      {
        name = "cpptest",
        open = "luaopen_cpptest",
        sources = { "cpptest.cpp" },
        include = { "." },
      },
    },
    -- The module uses the C++ runtime (exceptions, placement new).
    ldflags = { "-lstdc++" },
  },
}
