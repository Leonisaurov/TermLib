-- LuaNC Native SDK: authentic LuaSocket 3.1.0 (POSIX sources, pinned in
-- compiler/interop/vendor/luasocket) linked into the executable.
return {
  name = "luasocket",
  main = "main.lua",
  output = "luasocket_test",
  interop = {
    modules = {
      {
        name = "socket.core",
        open = "luaopen_socket_core",
        sources = {
          "../../vendor/luasocket/auxiliar.c",
          "../../vendor/luasocket/buffer.c",
          "../../vendor/luasocket/compat.c",
          "../../vendor/luasocket/except.c",
          "../../vendor/luasocket/inet.c",
          "../../vendor/luasocket/io.c",
          "../../vendor/luasocket/luasocket.c",
          "../../vendor/luasocket/options.c",
          "../../vendor/luasocket/select.c",
          "../../vendor/luasocket/tcp.c",
          "../../vendor/luasocket/timeout.c",
          "../../vendor/luasocket/udp.c",
          "../../vendor/luasocket/unix.c",
          "../../vendor/luasocket/unixdgram.c",
          "../../vendor/luasocket/unixstream.c",
          "../../vendor/luasocket/usocket.c",
        },
        include = { "../../vendor/luasocket" },
      },
    },
  },
}
