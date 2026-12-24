# Tasks reference project

A terminal task manager that exercises the everyday TermLib + LuaMake
workflow without any native dependency: a library bundle (`tasks_core`), a
CLI/TUI binary, a test target, file persistence and packaging.

```sh
# from the TermLib repository root
lua bin/luamake -P examples/reference/tasks build
lua bin/luamake -P examples/reference/tasks run tasks   # interactive TUI
lua bin/luamake -P examples/reference/tasks test
lua bin/luamake -P examples/reference/tasks package

# scriptable CLI (also works without TermLib installed)
lua examples/reference/tasks/main.lua --file /tmp/tasks.txt --add "write docs"
lua examples/reference/tasks/main.lua --file /tmp/tasks.txt --list
```

Inside the repository the TUI finds TermLib at `../../../src`; when the
project is relocated or copied elsewhere, set `TERMLIB_SRC` to a TermLib
source or installed tree before building/running.

## Optional LuaNC backend

LuaNC is never selected implicitly. With a compiler available (for example
`bin/luanc` from a native TermLib distribution or a built LuaNC checkout):

```sh
lua bin/luamake -P examples/reference/tasks --lua-backend=luanc --luanc=/path/to/luanc build
lua bin/luamake -P examples/reference/tasks --lua-backend=luanc --luanc=/path/to/luanc run tasks
```

That reuses LuaMake's existing structured manifest generator and LuaNC
runtime; the project itself contains no compiler or engine code.

## Keys

`a` add, `Enter` toggle, `d` delete, `Ctrl-F` focus filter, `Ctrl-Q` quit.
