# TermLib / luamake architecture

Both tools are written entirely in Lua (5.1 through 5.5, including LuaJIT).
No C modules, FFI bindings or embedded runtimes are used by production code.

## TermLib

```
                    ┌─────────────────────────────────────────────┐
                    │                    app                       │
                    │  event loop · focus ring · layers · regions  │
                    └───────┬──────────────┬──────────────┬────────┘
                            │              │              │
                     ┌──────▼─────┐  ┌─────▼──────┐  ┌────▼──────┐
                     │  widget    │  │  reactive  │  │  timers   │
                     │ tree       │  │ signals    │  │ (event)   │
                     └──────┬─────┘  └────────────┘  └───────────┘
                            │
          ┌─────────────────┼──────────────────┐
          │                 │                  │
   ┌──────▼──────┐   ┌──────▼──────┐   ┌───────▼───────┐
   │ widgets/*   │   │   screen    │   │    theme      │
   │ box, input, │   │ cell buffer │   │ role → style  │
   │ editor, ... │   │ diff render │   └───────────────┘
   └─────────────┘   └──────┬──────┘
                            │ writes ANSI
                     ┌──────▼──────┐        ┌───────────────┐
                     │  terminal   │◄───────┤ input parser  │
                     │ posix/dumb/ │ bytes  │ key/mouse/    │
                     │ headless    │        │ paste         │
                     └─────────────┘        └───────────────┘
                            ▲
                            │ text primitives
                  ┌─────────┴──────────┐
                  │ unicode · utf8 ·   │
                  │ wcwidth · style    │
                  └────────────────────┘
```

### Rendering pipeline

1. `app:relayout()` asks the terminal for its size and lays out the widget
   tree (`Widget:layout(rect)`), containers recursively assign child rects.
2. `app:draw()` clears the **back** buffer and asks every widget to draw into
   it (`Widget:draw(screen)`); containers push a clip rectangle and skip
   children outside it.
3. `screen:render(front, regions)` walks the back buffer cell by cell,
   compares with the front buffer and emits escape sequences only for changed
   runs (cursor moves are tracked to avoid redundant positioning).
4. Buffers swap: the new frame becomes `front`; in plain mode the frame is
   stored as text instead of escapes.

Cells store a grapheme cluster, an SGR style string and a width. Wide
characters occupy a lead cell plus a continuation cell, so overwriting either
half always clears both.

### Invalidation

`Widget:invalidate()` marks the widget's rectangle on the app. Rectangles are
expanded by one cell and merged when they overlap; after 16 regions the app
falls back to a full repaint. On the next frame only those regions are
repainted and only those regions are diffed, so unchanged areas cost nothing.
Any event also marks the frame dirty as a safety net for widgets that mutate
state without invalidating.

### Focus, layers and events

- Focus is a ring of focusable widgets in tree order. `Tab`/`Shift-Tab` cycle
  it when the focused widget does not consume the key.
- Layers (`app:push_layer`) stack above the root in z-order. A modal layer
  traps focus and keys; the previous focus is restored when it is popped.
- Events travel through a capture phase (root to target's parent,
  `Widget:on_capture`) and then bubble from the target upwards
  (`Widget:handle` returns true when consumed).
- `app:capture_mouse(widget)` routes mouse events to one widget until the
  release event, which is how sliders and split panes implement dragging.

### Reactivity

`termlib.reactive` provides signals, computed values, effects and batching
with dependency tracking. Widgets opt in with `widget:bind(source, apply)` or
`widget:effect(fn)`; effects are disposed when the widget detaches. There is
no virtual DOM: effects update widget fields and invalidate their region, and
the normal renderer repaints only that region.

### Timers

`termlib.event.timers` is a cooperative timer wheel on a millisecond counter
advanced by the event loop (100 ms per idle tick). Lua's standard library has
no monotonic wall clock (`os.clock` is CPU time and is deliberately not used
for scheduling), so timers have 100 ms granularity and pause while a blocking
read is in progress. In the plain-text backend, time advances between input
lines. Signal handlers cannot be installed from pure Lua; the app restores the
terminal on normal exits and on Lua errors (`pcall` + cleanup), not on SIGKILL.

### Backends

| Backend | When | Behaviour |
| --- | --- | --- |
| `posix` | stdin/stdout are a terminal | `stty` raw mode, timed reads (`min 0 time 1`), ANSI output |
| `dumb` | not a terminal | one key token per input line, final frame printed as text |
| `headless` | tests / `script` option | fully scripted input and captured output |

A custom backend only needs `size, raw, write, flush, read, alt_screen,
write_plain, close` plus the `plain` and `timed` fields.

### Shared process engine (`shared/process.lua`)

Used by both luamake and TermLib Studio. A command is launched through the
shell in the background with stdout/stderr redirected to files:

```
(cmd; echo $? > status) > stdout 2> stderr < /dev/null & echo $! > pid
```

Lua can then poll the status file and read output progressively by offset
without blocking. POSIX-dependent guarantees: the shell, background jobs,
`kill`, `sleep`, `mktemp`. Guarantees that do **not** exist in pure Lua:
signal handlers, reliable descendant supervision, and a monotonic clock
(timeouts are counted in poll intervals). Cancellation kills the launched
shell; descendants may survive, and a cancelled job reports a synthesized
status instead of pretending the OS reported one.

## luamake

```
 xmake.lua ──► project loader ──► targets ──► planner ──► scheduler ──► OS
 (Lua DSL)      (sandbox env)     (kinds,     (per-file     (io.popen     processes
                                  deps,       tasks, DAG)    parallel
                                  files)                      batches)
                                   │
                                   ├──► cache (.luamake/cache.lua, atomic writes)
                                   └──► package manager (semver, lockfile, sha256)
```

- **Loader**: `xmake.lua` is executed as Lua in an environment that provides
  the DSL plus the standard library. It is executable code by design: there is
  no security sandbox (see the trust model in `docs/luamake.md`).
- **Planner**: each target becomes a set of tasks. Native targets get one
  compile task per source file plus a link/archive task; Lua targets get one
  builder task. Dependencies between targets are task dependencies.
- **Signatures**: compile tasks hash the source, headers found in the previous
  depfile, flags, toolchain, mode and kind. Link tasks hash the object
  signatures, link flags and dependency signatures. A target is skipped when
  its signature and outputs still match, so header, flag and toolchain changes
  invalidate exactly what depends on them.
- **Scheduler**: a dynamic ready queue. A task starts immediately when its
  dependencies are done and a slot is free; priority is the longest chain of
  dependents (critical path). Up to `-j` shell processes run concurrently
  through the shared process engine - real OS processes, not coroutines.
  Failures stop new launches (drain running jobs) unless `-k` is given;
  dependents of failed tasks are reported as skipped.
- **Process engine**: `shared/process.lua` launches commands in the
  background, polls their status/output files, recovers exit codes, supports
  timeouts and best-effort cancellation. Studio uses the same engine for
  asynchronous builds.
- **Cache**: content-hash based, written atomically (temp file + rename). A
  project lock file prevents concurrent builds of the same project.
- **Packages**: requirements in `xmake.lua` are resolved with semver
  constraints against local/remote repositories, installed into
  `.luamake/packages`, verified with a pure-Lua SHA-256 and recorded in
  `luamake.lock`.

### Compatibility strategy

Lua has no integer type on 5.1/LuaJIT and no bitwise operators before 5.3, so
hot primitives are chosen at load time: native operators where the interpreter
supports them, an arithmetic fallback elsewhere (both are tested against the
same vectors). The same pattern is used for file APIs (`setfenv`/`loadfile`
with an environment on 5.1, `loadfile(path, "t", env)` on 5.2+).
