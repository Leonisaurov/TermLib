# Provenance: LuaSocket

- Upstream: https://github.com/lunarmodules/luasocket
- Tag: `v3.1.0`, commit `95b7efa9da506ef968c1347edf3fc56370f0deed`
- License: MIT (see `LICENSE`)
- Files copied unmodified: the POSIX C sources and headers of `src/`
  (`auxiliar`, `buffer`, `compat`, `except`, `inet`, `io`, `luasocket`,
  `options`, `select`, `tcp`, `timeout`, `udp`, `unix`, `unixdgram`,
  `unixstream`, `usocket`, `wsocket`, their headers, `socket.h`,
  `pierror.h`) plus `LICENSE`.
- Not copied: `mime.c`, `serial.c`, `wsocket.c`'s Windows branches (the
  Windows sources are vendored but only compiled on Windows), and the Lua
  modules (`socket.lua`, `ltn12.lua`, ...), which the tests load from the
  upstream tree when needed.
- Adaptation: none.  The SDK provides the Lua headers the library
  includes (`lua.h`, `lauxlib.h`, `luaconf.h` via `lua.hpp` shims), so the
  source compiles as published.
