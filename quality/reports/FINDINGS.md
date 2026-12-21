# Quality-lab findings

Status of every entry is one of **CONFIRMED** (minimal reproduction run on the
pinned commits), **INCIERTO** (needs more evidence) or **KNOWN** (already
documented by the product as a limitation). Message *text* differences are not
findings: Lua never contracts runtime diagnostic wording.

Pins: TermLib `2f56c16`, LuaNC `34a754e`. Oracle: PUC Lua 5.4.9.

| ID | Severity | Component | Summary | Status |
| --- | --- | --- | --- | --- |
| QA-001 | critical | LuaNC runtime (`luanc_lib.c:165`) | `pairs` honours `__pairs` (5.3 semantics) and overflows a 2-slot stack buffer with a 3-result call: stack smashing, SIGABRT | CONFIRMED |
| QA-002 | medium | LuaNC `string.format` | `%q` quotes numbers/booleans/nil, so the result no longer round-trips as the same type | CONFIRMED |
| QA-003 | medium | LuaNC `coroutine.wrap` | an error raised inside a wrapped coroutine loses its error object (`false, nil` instead of `false, "wrapped"`); -O2 masks it | CONFIRMED |
| QA-004 | medium | LuaNC GC | ephemeron tables do not converge: a cycle key<->value through weak keys is never collected | CONFIRMED |
| QA-005 | medium | LuaNC `collectgarbage` | `isrunning` returns `0` (truthy) instead of a boolean; mode switches return numbers instead of the previous mode name; an unknown option is silently accepted | CONFIRMED |
| QA-006 | high | LuaNC standard library | documented "math/string/table/os/io" surface is incomplete: 24 functions missing (list below) | CONFIRMED |
| QA-007 | medium | LuaNC `io.lines` | `io.lines(name, fmt...)` fails with `bad argument #2 to 'read' (invalid format)` | CONFIRMED |
| QA-008 | medium | LuaNC `os.date` | `os.date("*t", t)` and `os.date("!*t", t)` return a string instead of a table | CONFIRMED |
| QA-009 | low | LuaNC `utf8.offset` | `utf8.offset(s, n, i)` accepts `i` on a continuation byte where the reference raises | CONFIRMED |

## QA-001 - `__pairs` stack buffer overflow (critical)

Component: `compiler/src/luanc/backend/c/runtime/luanc_lib.c:165-176`
(`lib_pairs`). Commit: LuaNC `34a754e`.

```lua
local t = setmetatable({}, { __pairs = function() return next, {}, nil end })
for _ in pairs(t) do end
print("survived")
```

- Expected: `survived` (Lua 5.4 `pairs` ignores `__pairs`; it was removed in 5.4).
- Observed: `*** stack smashing detected ***: terminated`, SIGABRT (exit 134).
- Cause: `lnc_value base[2]; lnc_call(S, base, 1, 3);` writes three results into
  a two-element array and then reads `base[2]`. The `__pairs` lookup itself is
  also Lua 5.3 behaviour, not 5.4.
- Regression test: `quality/corpus/valid/04_meta.lua` (`pairs.ignores.pairs`).
- Recommendation: drop the `__pairs` lookup for 5.4 parity; if it is kept for a
  compatibility mode, size the buffer to the requested results and check
  `outcap` on every write.

## QA-002 - `string.format("%q", ...)` quotes everything (medium)

Component: LuaNC string library. Commit: LuaNC `34a754e`.

```lua
print(string.format("%q %q %q", 1.5, 42, true))
```

- Expected (PUC 5.4.9): `0x1.8p+0 42 true` (readable back as the same values;
  `math.mininteger` is emitted as `0x8000000000000000` for exactly this reason).
- Observed: `"1.5" "42" "true"` - strings, so a round-trip through `load`
  returns the wrong types.
- Regression test: `quality/corpus/valid/17_format.lua` (`q.numbers`,
  `q.bool.nil`).

## QA-003 - `coroutine.wrap` loses the error object (medium)

Component: LuaNC coroutine library. Commit: LuaNC `34a754e`. Levels: -O0 and
-O1 fail; -O2 passes (the optimizer changes the code path).

```lua
local f = coroutine.wrap(function() error("wrapped", 0) end)
local ok, err = pcall(f)
print(ok, err)
```

- Expected: `false wrapped`.
- Observed: `false nil`.
- Note: `coroutine.resume` preserves the message (covered by
  `error.in.coroutine` in `06_coroutines.lua`); the loss is specific to `wrap`.
- Regression test: `quality/corpus/valid/06_coroutines.lua` (`wrap.error`).

## QA-004 - ephemeron cycles are not collected (medium)

Component: LuaNC mark-and-sweep GC. Commit: LuaNC `34a754e`.

```lua
local e = setmetatable({}, { __mode = "k" })
do local k1, k2 = {}, {}; e[k1] = k2; e[k2] = { k1 } end
collectgarbage(); collectgarbage()
print(next(e) == nil)
```

- Expected: `true` (Lua 5.4 manual: in an ephemeron table a key is reachable
  only if it is itself reachable, not because its value is).
- Observed: `false`: the entries survive forever (a leak, and stale weak
  entries).
- Regression test: `quality/corpus/valid/07_weak_finalizers.lua`
  (`ephemeron.chain`). The single ephemeron and the reachable-key case pass.

## QA-005 - `collectgarbage` options (medium)

Component: `luanc_lib.c:366-386` (`lib_collectgarbage`). Commit: LuaNC
`34a754e`.

```lua
print(collectgarbage("isrunning"))
print(pcall(collectgarbage, "nonsense"))
print(collectgarbage("incremental"))
```

- Expected: `true` / `false  bad argument ...` / the previous mode name
  (`"generational"` or `"incremental"`).
- Observed: `0` / `true 0` / `0`.
- Impact: `isrunning` is always truthy, so code that checks it cannot notice a
  stopped collector; an invalid option is silently ignored; there is no
  incremental/generational mode selection at all.
- Regression test: `quality/corpus/valid/08_gc.lua`.

## QA-006 - standard library surface incomplete (high)

Component: LuaNC native standard library. Commit: LuaNC `34a754e`. The README
claims "Standard library | base, string (with patterns), table, math, os, io
(file handles), utf8, coroutine"; the runtime is missing:

- base: `warn`
- string: `pack`, `packsize`, `unpack`
- table: `move`
- math: `acos`, `asin`, `atan`, `cos`, `deg`, `exp`, `log`, `modf`, `rad`,
  `sin`, `tan`, `ult`
- io: `tmpfile`
- os: `setlocale`
- package: `cpath`, `loadlib`, `path`, `searchers`, `searchpath`

Every one is `nil` in the compiled program, so a normal Lua 5.4 program that
uses `math.sin` or `table.move` fails with "attempt to call a nil value".
`io.lines` with formats and `os.date("*t")` additionally misbehave (QA-007,
QA-008).

- Regression test: `quality/corpus/valid/23_stdlib_inventory.lua`.
- Recommendation: either implement them or list them in
  `docs/limitations.md`; silence is what the audit flags.

## QA-007 - `io.lines` ignores read formats (medium)

```lua
local f = assert(io.open("qa007.txt", "w")); f:write("1 2\n"); f:close()
for a, b in io.lines("qa007.txt", "n", "n") do print(a + b) end
os.remove("qa007.txt")
```

- Expected: `3`.
- Observed: `bad argument #2 to 'read' (invalid format)`.
- Regression test: `quality/corpus/valid/18_io.lua` (`file.lines.formats`).

## QA-008 - `os.date("*t")` returns a string (medium)

```lua
local t = os.date("!*t", 0)
print(type(t), t.year)
```

- Expected: `table  1970`.
- Observed: `string  nil` (the `*t` format is not recognised; the string is
  the formatted date).
- Regression test: `quality/corpus/valid/18_io.lua` (`os.date.table`).

## QA-009 - `utf8.offset` does not validate the initial position (low)

```lua
print(pcall(utf8.offset, "héllo", 1, 3))
```

- Expected: `false  ... initial position is a continuation byte`.
- Observed: `true  3`.
- Regression test: `quality/corpus/valid/11_utf8.lua` (`offset.mid`).
