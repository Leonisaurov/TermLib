# Quality-lab findings

**Q11 update (2026-12-24, product `eb797c0`, lab `ebbf958`, run 51597901696):**
QA-020, QA-021, QA-033 and QA-034 are corrected in the lab with executed
evidence (see their rows and `reports/Q11_FOCUSED_VALIDATION.md`); QA-003,
QA-035 and QA-036 remain open. Q9 verdicts at `2c4f2f8` are preserved
historically.

Status of every entry is one of **CONFIRMED** (minimal reproduction run on the
pinned commits), **INCIERTO** (needs more evidence) or **KNOWN** (already
documented by the product as a limitation). Message *text* differences are not
findings: Lua never contracts runtime diagnostic wording.

Pins: product `2f56c16` (main `e56c1ec` differs only in docs/corpus), LuaNC
G5 `34a754e` (original) and G6 `82073ee` (current). Every entry was re-checked
at G6: 15 of 16 reproduce at `-O1` (QA-003 is nondeterministic, see below).
The `Commit:` line inside each entry names where it was first confirmed.
Minimal cases: `quality/repro/cases/QA-XXX.lua`, run with
`quality/repro/run.lua --levels=1 --baseline=quality/repro/baseline.txt`.
Owner of all entries: the LuaNC agent (runtime, libraries, diagnostics).

The previous agent's handoff mentioned 17 findings; 16 stable IDs were
inherited (QA-001..QA-016). The claimed seventeenth was never written down and
cannot be recovered. QA-017 (register limit) and QA-018 (a published tip whose
runtime does not compile) are *new* findings of this lab, not that lost one.

| ID | Severity | Component | Summary | Status |
| --- | --- | --- | --- | --- |
| QA-001 | critical | LuaNC runtime (`luanc_lib.c:165`) | `pairs` overflows a 2-slot stack buffer with a 3-result `__pairs` call: stack smashing, SIGABRT (`__pairs` itself is Lua 5.4 semantics, verified with PUC 5.4.9) | CONFIRMED |
| QA-002 | medium | LuaNC `string.format` | `%q` quotes numbers/booleans/nil, so the result no longer round-trips as the same type | CONFIRMED |
| QA-003 | high | LuaNC `coroutine.wrap` | an error raised inside a wrapped coroutine loses its error object (`false, nil` instead of `false, "wrapped"`); **non-deterministic across runs at the same level** | STILL OPEN: the 50x repro run was green at G9, G10 and G11, but the corpus `06_coroutines` fails in some campaigns and passes in others (failed at G9; XPASS at G10 and G11, Q8 deep run 51402348472) - nondeterministic, kept listed |
| QA-004 | medium | LuaNC GC | ephemeron tables do not converge: a cycle key<->value through weak keys is never collected | CORRECTED at `b712999` (repro + corpus gc50, run 50938705768); a regression reopens it |
| QA-005 | medium | LuaNC `collectgarbage` | `isrunning` returns `0` (truthy) instead of a boolean; mode switches return numbers instead of the previous mode name; an unknown option is silently accepted | CONFIRMED |
| QA-006 | high | LuaNC standard library | documented "math/string/table/os/io" surface is incomplete: 24 functions missing (list below) | CONFIRMED |
| QA-007 | medium | LuaNC `io.lines` | `io.lines(name, fmt...)` fails with `bad argument #2 to 'read' (invalid format)` | CORRECTED at `b712999` (repro all levels, run 50938705768) |
| QA-008 | medium | LuaNC `os.date` | `os.date("*t", t)` and `os.date("!*t", t)` return a string instead of a table | CONFIRMED |
| QA-009 | low | LuaNC `utf8.offset` | `utf8.offset(s, n, i)` accepts `i` on a continuation byte where the reference raises | CONFIRMED |
| QA-010 | low | LuaNC diagnostics | a semantic diagnostic lacks the documented `:col:` field (`too many local variables`) | CONFIRMED |
| QA-011 | medium | LuaNC semantic | valid `<close>` in a multi-assignment (`local w, y <close>, z = f()`) is rejected at compile time | CONFIRMED |
| QA-012 | high | LuaNC module system | no standard-library module is resolvable by `require` (`math`, `string`, `table`, `os`, `io`, `utf8`, `coroutine`, `package`): compile-time "module not found" | CONFIRMED |
| QA-013 | medium | LuaNC pattern library | `gsub` inserts extra substitutions when a pattern can match the empty string right after a match | CONFIRMED |
| QA-014 | medium | LuaNC table library | `table.unpack(t, 0, 2^31-1)` does not raise "too many results" | CONFIRMED |
| QA-015 | medium | LuaNC table library | `table.sort` accepts an invalid order function instead of raising; a huge `__len` is not rejected | CONFIRMED |
| QA-016 | low | LuaNC table library | `table.insert` accepts a non-integer `__len` | CONFIRMED |
| QA-017 | medium | LuaNC register allocation | valid Lua rejected: "function or expression needs too many registers" (no `line:col`) | CONFIRMED |
| QA-018 | critical | LuaNC runtime C (`luanc_lib.c:2683`) | at `353915b` `lib_package_searchpath` is defined inside `lnc_openlibs`: the runtime does not compile | CONFIRMED |
| QA-019 | high | LuaMake G12 resolver | at `5158159` `test_package` "keeps a valid solution..." fails: expected 1.0, got 2.0 | CORRECTED at `f2c28b7` (TermLib suite green, run 50938705768) |
| QA-020 | high | LuaMake package launcher | at `5158159` the masked-interpreter contract modality invokes `lua5.4` for `pkgapp` (2 checks) | PARTIAL at `53d9671` (run 50964079619): four contract modalities pass 22/22, including interpreters masked (`ab492ba` fixed the `luanc_rt.h` lookup); the launcher probe still invokes an interpreter (exit 99); unchanged at `dede078` (Q6 g11 run 51002739077) and at G14 `2c4f2f8` (Q9 g11 run 51442144114: four modalities 22/22, probe FAIL exit 99, "a Lua interpreter was invoked"); **CORRECTED in the lab at `eb797c0` (Q11 run 51597901696)**: the Q9 probe inherited the lab job's `LUA=lua5.4` and exercised the documented override; the independent probe with `env -u LUA` and interpreter shims masked passes (`launcher-ok`), and an explicit `LUA=lua5.4` override is checked separately (exit 99). Q9 verdict at `2c4f2f8` stays historical |
| QA-021 | medium | Studio | at `5158159` the completion and diagnostics dialogs do not open in the PTY E2E | CONTEXT-DEPENDENT at `53d9671`: 3/3 fail only `completion dialog opened` in the long g11 job, but 3/3 pass in a minimal job that mirrors the owner's matrix job (run 50987795827); completion inserts text. Documented limitation, regression kept; repeated at `dede078` (Q6 g11 run 51002739077) and at G14 `2c4f2f8` (Q9 g11 run 51442144114, 3/3 fail); **CORRECTED in the lab at `eb797c0` (Q11 run 51597901696)**: `lua-language-server 3.19.4` and `clangd` are verified on PATH before the E2E in an earlier step (`GITHUB_PATH` applies to later steps), and Studio E2E passes 3/3 attempts with 19/19 checks each, completion dialog/insertion included. Q9 verdict at `2c4f2f8` stays historical |
| QA-022 | medium | LuaNC `__eq` | at `e0860e2`, `a == b` with two distinct metatables returns false; PUC tries the first operand's `__eq` (true) | CORRECTED at `b712999` (repro all levels, run 50938705768) |
| QA-023 | high | LuaNC runtime | at `e0860e2`, official `closure.lua` native run exceeds 120 s (possible hang) | CORRECTED at G11 `8c9ed1e` with executed evidence: `closure` passes in both modes (XPASS over a TIMEOUT baseline, Q8 deep run 51402348472); a regression reopens it |
| QA-024 | medium | LuaNC `string.pack` | official `tpack.lua:41`: `unpack("B", pack("B", 0xff))` round-trip fails | CONFIRMED |
| QA-025 | high | LuaNC Native Dynamic | a chunk loaded without env mutated the loader's local `t` (PUC: global) | CORRECTED at G9 `592640c` (`dyn_06_references` passes, Q6 deep run 51002685106); promoted to mandatory |
| QA-026 | medium | LuaNC-native Studio | PTY suite: `start text 'Studio' never rendered` (repeat to separate flake) | CONFIRMED at G9, G10 and G11 (Q8 deep run 51402348472). Q9 at G14: **not reproduced** with the product's updated harness (g11 run 51442144114: `g11-pty-studio` passes; the harness now identifies Studio by its Files panel, since the app draws no product title) while `ab920b2`'s older harness still fails the `Studio` start text (deep run 51447124846). The start-text expectation was the harness's, not the app's; kept listed until the owner confirms |
| QA-027 | medium | LuaNC comparison | `<=` does not fall back to `__lt` (`04_meta` le.fallback errors; PUC gives `true false`) | CORRECTED at `b712999` (corpus `04_meta` all levels, run 50938705768) |
| QA-028 | high | LuaNC base library `ipairs` | `ipairs` does not follow `__index`: a table whose values come from the metamethod iterates zero times (PUC: `1=10,2=20,3=30`) | CORRECTED at `ff212b4` (`84fa711`; repro + corpus all levels, run 50964060392); a regression reopens it |
| QA-029 | critical | LuaNC runtime | official `utf8.lua`: `*** stack smashing detected ***: terminated` (SIGABRT) at `b712999`; the file previously failed with a normal assertion | CORRECTED at G9 `592640c`: no crash in strict or dynamic (Q6 deep run 51002685106); strict stops at the AOT boundary (:32) and dynamic fails at :178 - separate conformance gaps, not the crash |
| QA-030 | high | Native distribution | after relocation the C project phase fails: `the native module was built with a different LuaNC runtime than this host` | CORRECTED at `53d9671` (run 50964079619: restore, upgrade, rollback, relocate, use, uninstall green; `d7f9de0` showed the test had been deleting a live runtime file - the identity check was right); a regression reopens it |
| QA-031 | low | LuaNC pattern library (`luanc_pattern.c:56`) | `buf_add` calls `memcpy` with a null destination (zero-length add on an empty buffer) | G10: fixed in the source (`buf_add` returns when n == 0); UBSan no longer reports it in the G10 deep run, but `pm` stops at :211 before that path, so the executed confirmation is partial. G11: UBSan clean again (ASan focused run 51402411535 on `pm`, `nextvar`; `pm` still stops at :211, `nextvar` passes): the executed confirmation of that path is still partial |
| QA-032 | low | LuaNC base library (`luanc_lib.c:257`) | `ipairs` counter `i++` overflows at `math.maxinteger` (signed overflow UB; the reference increments unsigned) | G10: fixed in the source (unsigned increment like the reference); UBSan no longer reports it. G11 `8c9ed1e`: `nextvar` passes in both modes (Q8 deep run 51402348472), so the correction is confirmed by execution; mandatory regression |
| QA-033 | high | LuaNC runtime (`luanc_rt.c`) | ASan heap-use-after-free in `lnc_hashvalue` from `lnc_table_find` under the lume suite at Interop `f618c79` | FIX OBSERVED at Interop `249a03a` (`7c5a79e` roots C-array call values; run 50991667443 ASan+UBSan+GC stress green) - **CORRECTED with executed evidence at `eb797c0` (Q11 run 51597901696)**: ASan+UBSan Interop suite 25/25 and GC-stress 50 suite 25/25 both pass the authentic lume suite with no heap-use-after-free |
| QA-034 | medium | Interop LOVE tooling | `love_native_build.sh` committed `100644` -> `Permission denied`, exit 126 | FIXED IN THE SOURCE at Interop `249a03a` (`git ls-tree`: `100755`; `05a3ff6` also invokes it through bash) - **CORRECTED with executed evidence at `eb797c0` (Q11 runs 51597901696/51597911609)**: the tree carries mode `100755`, the build path invokes it through bash, and the independent LÖVE Native L1/L2/L3/video/joystick/portable-package run passes |
| QA-035 | critical | LuaNC runtime | official `coroutine.lua` segfaults (signal 11) at G9 | CONFIRMED at `592640c`: CRASH in strict and dynamic (Q6 deep run 51002685106) and in the g11 campaign (51002739077, official sample against LuaNC `592640c`); ASan run 51008222593 does not reproduce it (known :238 failure instead); NOT reproduced at G10 (Q7 deep run 51243955030, both modes) nor at G11 (Q8 deep run 51402348472: `coroutine` passes both modes; ASan run 51402411535 XPASS) - intermittent, not closed; site not named. At Q11 `eb797c0` (run 51597901696) `coroutine` passes strict, dynamic and focused ASan/UBSan (XPASS), still intermittent and not closed |
| QA-036 | critical | LuaNC runtime | official `calls.lua` segfaults (signal 11) in Native Dynamic at G9 | CONFIRMED at `592640c` (CRASH, dynamic only, Q6 deep run 51002685106); not reproduced at G10 (dynamic TIMEOUT) nor at G11 (Q8 deep run 51402348472: strict KNOWN at `:80`, dynamic TIMEOUT NEW) - intermittent, not closed; site not named |

## Status at LuaNC `e0860e2` (run 50893984444, 2026-12-21)

Executed classification of the repro cases at `-O0/-O1/-O2`:

- **CORRECTED**: QA-001, QA-002, QA-005, QA-006, QA-008, QA-009, QA-010,
  QA-011, QA-012, QA-014, QA-015, QA-016, QA-017, QA-018 (the runtime compiles
  again and every campaign ran).
- **PENDING**: QA-004 (ephemeron cycle), QA-007 (`io.lines` formats), QA-013
  (`gsub` empty match).
- **NONDETERMINISTIC**: QA-003.
- **NEW**: QA-022 (`__eq`), QA-023 (`closure.lua` timeout).
- **Product side** (integration `5158159`): QA-019, QA-020, QA-021.

The sections below keep their original descriptions; this table supersedes
their current status.

## QA-001 - `__pairs` stack buffer overflow (critical)

Component: `compiler/src/luanc/backend/c/runtime/luanc_lib.c:165-176`
(`lib_pairs`). Commit: LuaNC `34a754e`.

```lua
local t = setmetatable({}, { __pairs = function() return next, {}, nil end })
for _ in pairs(t) do end
print("survived")
```

- Expected: `survived`. PUC Lua 5.4.9 honours `__pairs` (checked: `pairs(t)`
  returns the metamethod's iterator, not `next`), so the lookup is correct
  semantics; only the buffer size is wrong.
- Observed: `*** stack smashing detected ***: terminated`, SIGABRT (exit 134).
- Cause: `lnc_value base[2]; lnc_call(S, base, 1, 3);` writes three results into
  a two-element array and then reads `base[2]`.
- Regression test: `quality/corpus/valid/04_meta.lua` (`pairs.honours.pairs`).
- Recommendation: size the buffer to the requested results and check `outcap`
  on every write. Keep the `__pairs` lookup: it is Lua 5.4 semantics.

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

## QA-003 - `coroutine.wrap` loses the error object (high)

Component: LuaNC coroutine library. Commit: LuaNC `34a754e`. **Nondeterministic**:
the same binary passes or fails from one run to the next at -O0, -O1 and -O2
(five runs per level: O0 2/5 same, O1 3/5, O2 3/5), a symptom of uninitialized
state rather than an optimization artifact.

```lua
local f = coroutine.wrap(function() error("wrapped", 0) end)
local ok, err = pcall(f)
print(ok, err)
```

- Expected: `false wrapped`.
- Observed: `false nil` (sometimes).
- Evidence at G6: the corpus executable (compiled from
  `quality/corpus/valid/06_coroutines.lua` at `-O1`) lost the error object in
  **24 of 50 runs**. Standalone variants (direct `pcall`, 200-iteration loop,
  nested `pcall`/`table.pack`) did not reproduce it (20/20 and 5x200 runs OK),
  so the minimal snippet is necessary but not sufficient: the failure depends
  on prior heap/coroutine state. Absence in the snippet is not a fix.
- Note: `coroutine.resume` preserves the message (covered by
  `error.in.coroutine` in `06_coroutines.lua`); the loss is specific to `wrap`.
- Regression test: `quality/corpus/valid/06_coroutines.lua` (`wrap.error`),
  tracked in `quality/baseline.txt` with a `*` level because of the flakiness.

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

## QA-010 - diagnostic without the documented column (low)

`luanc: @file:201: semantic: too many local variables (limit is 200)` -
`docs/contracts.md` documents `luanc: <chunkname>:<line>:<col>: <stage>:
<message>`, and this semantic diagnostic has no `<col>`.

- Reproduction: a file with 201 `local xN = 1` lines
  (`quality/fuzz` invalid mode finds it too).
- Regression test: `quality/fuzz/run.lua --mode=invalid` reports it as
  `DIAG_FORMAT` (non-fatal).

## QA-011 - `<close>` in a multi-assignment is rejected (medium)

```lua
local function f() return 1, setmetatable({}, { __close = function() end }), 3 end
local w, y <close>, z = f()
print(w, z)
```

- Expected: `1  3`.
- Observed: compile error
  `semantic: to-be-closed variable must have a value`.
- Regression test: `quality/corpus/valid/24_close_multi.lua`.

## QA-012 - standard modules cannot be required (high)

```lua
local utf8 = require("utf8")
print(type(utf8))
```

- Expected: `table`.
- Observed: compile-time `semantic: module 'utf8' not found`.
- The same happens for `math`, `string`, `table`, `os`, `io`, `coroutine`
  and `package` (`quality/scripts/require_probe.lua`, 10/10 rejected).
  `require("debug")`/`require("bit32")` are expected to fail for documented
  reasons; the other eight are standard modules of the runtime that is
  already linked in.
- Recommendation: register the standard modules in the compiled registry
  (`package.loaded`/`preload`) so the static resolver accepts them.

## QA-013 - `gsub` and empty matches (medium)

```lua
print(("a b cd"):gsub(" *", "-"))
```

- Expected: `-a-b-c-d-  5`.
- Observed: `-a--b--c-d-  7` (an extra substitution after every non-empty
  match, because the empty match at the end position is not skipped).
- The same off-by-one appears with `"b*"` and with `" *"` on spaces.
- Regression test: `quality/corpus/valid/25_official.lua`
  (`gsub.empty.match*`); found by the official `pm.lua`.

## QA-014 - `table.unpack` without range protection (medium)

```lua
print(pcall(table.unpack, {}, 0, (1 << 31) - 1))
```

- Expected: `false  too many results to unpack`.
- Observed: `true` (LuaNC attempts the range instead of rejecting it; a real
  table would turn this into a huge allocation).
- Regression test: `quality/corpus/valid/25_official.lua`
  (`unpack.too.many`); found by the official `sort.lua`.

## QA-015 - `table.sort` validation (medium)

```lua
print(pcall(table.sort, { 1, 2, 3, 4 }, function() return true end))
local a = setmetatable({}, { __len = function() return math.maxinteger end })
print(pcall(table.sort, a))
```

- Expected: `false` twice (invalid order function; array too big).
- Observed: `true` twice.
- Regression test: `quality/corpus/valid/25_official.lua`
  (`sort.invalid.order`, `sort.too.big`); found by the official `sort.lua`.

## QA-016 - `table.insert` accepts a non-integer length (low)

```lua
local t = setmetatable({}, { __len = function() return "abc" end })
print(pcall(table.insert, t, 1))
```

- Expected: `false  object length is not an integer`.
- Observed: `true`.
- Regression test: `quality/corpus/valid/25_official.lua`
  (`len.not.integer.insert`); found by the official `sort.lua`.

## QA-017 - valid program rejected by the register limit (medium)

Component: LuaNC semantic analysis / register allocation. Commit: LuaNC
`ec99150` (deep CI run `quality-deep-5`, 50752531559).

```lua
-- quality/repro/cases/QA-017.lua (180 lines, reduced by the fuzzer)
while n2 > 0 do
  ...
end
```

- Expected: the program compiles. It is valid Lua: PUC Lua 5.4 parses it and
  ran the original generated program.
- Observed at `-O0`, `-O1` and `-O2`:
  `luanc: @<file>: semantic: function or expression needs too many registers`,
  exit 1. The diagnostic also lacks the documented `:line:col:` (same class as
  QA-010).
- Provenance: generated by the seeded fuzzer (seed 41), 9915 bytes, reduced to
  6129 bytes while the diagnostic stage and message were preserved.
- Recommendation: Lua allows up to 255 registers per function; report the
  offending function and location, and either raise the limit or release
  registers of dead locals.

## QA-018 - the published LuaNC tip does not compile its runtime (critical)

Component: `compiler/src/luanc/backend/c/runtime/luanc_lib.c`. Commit: LuaNC
`353915b` (tip of `feat/lua-native-compiler` on 2026-12-21; may be fixed by a
later commit - the affected revision stays recorded).

- Observed: every differential program fails at C compile time with an error
  in `lnc_openlibs` at `luanc_lib.c:2683:12` (the definition of
  `lib_package_searchpath`). The corpus went from 47 OK to **0 OK, 96 NEW**
  (`quality/reports/corpus-353915b-broken.*`, CI run 50887142799).
- Independent static evidence (no compiler needed): with comments and
  strings stripped, the brace depth before line 2683 is 1, i.e. the new
  function is defined *inside* `lnc_openlibs`; the closing brace of
  `lnc_openlibs` is missing before it.
- Impact: any consumer of that revision cannot build a native program.
- Process note: the run's gate was still non-blocking at that moment, so the
  job looked green despite 96 new failures; the gate now fails the job.
- Recommendation: close `lnc_openlibs` before `lib_package_searchpath` (and
  check the surrounding merge).

## QA-019 - G12 resolver test fails at the integration tip (high)

Component: LuaMake package resolver (`luamake/package.lua`). Revision: product
`5158159` (`integration/g10-luanc` tip, G12 resolver), CI run 50888323359.

- Command: `lua5.4 tests/run.lua` from the materialized product tree.
- Observed: `701 passed, 1 failed` ->
  `FAIL: package manager / keeps a valid solution when the preferred
  constraints cannot be met`, `tests/test_package.lua:296: expected 1.0,
  got 2.0`.
- Impact: after reconsidering a selection, the resolver returns a version that
  does not satisfy the test's constraint set. Deterministic logic, not a
  timing issue.
- Owner: main TermLib/LuaMake agent. Recommendation: fix the resolver and keep
  the test mandatory.

## QA-020 - native contract, masked modality invokes an interpreter (high)

Component: package application launcher. Revision: product `5158159`, CI run
50888323359.

- Command: `lua5.4 tools/g10_native_contract.lua` (four modalities, 22 checks
  each).
- Observed: `20 passed, 2 failed` in the masked-interpreter modality:
  `FAIL package app runs`, `FAIL package modules load` ->
  `a Lua interpreter was invoked: .../no-lua/lua5.4` for target `pkgapp`.
- Condition: apt `lua5.4` on PATH (the shim shadows the bare name only). The
  product's own CI passed this modality at G11, so the launcher likely bakes a
  bare interpreter name here; the claim "no interpreter after bootstrap" is
  not proven for this artifact.
- Owner: main TermLib/LuaMake agent.
- **Q4 update at `53d9671`** (g11 run 50964079619): the four contract
  modalities now pass 22/22, including `native, interpreters masked`:
  `ab492ba` fixed the C runtime lookup from nested build directories
  (`find_runtime_dir`), so the `luanc_rt.h` symptom is gone. The launcher probe
  still fails: a binary target built by the native LuaMake, run as
  `./build/bin/hello` with only interpreter shims on PATH, invokes
  `.../no-lua/lua5.4` (exit 99). The remaining defect is the launcher's
  interpreter dependency for binary targets, not header discovery.

## QA-021 - Studio E2E dialogs do not open (medium)

Component: Studio. Revision: product `5158159`, CI run 50888323359.

- Command: `python3 tests/studio_e2e.py` (real PTY, lua-language-server
  3.19.4).
- Observed: `FAIL completion dialog opened`, `FAIL diagnostics dialog opened`;
  `PASS clean exit (Ctrl-Q)`.
- Could be LSP timing or a real regression after G11; the product's ten-run
  research job is the right place to separate them. Recorded, not excused.
- Owner: main TermLib/Studio agent.
- **Q4 update at `53d9671`** (g11 runs 50964079619 and 50967041295): three
  synchronized attempts in the second run all fail on the same assertion -
  `stage completion: 'Completion (' never appeared in 15.0s`, then
  `FAIL completion dialog opened`, while `completion inserted text into the
  buffer` passes and every other check (git panel, diff, diagnostics dialog,
  run/cancel, clean exit) passes. The product's `Studio end-to-end` matrix job
  and its ten-run research job are green at the same commit with the same
  pinned lua-language-server 3.19.4 and clangd. So the assertion is
  environment/load-sensitive (the popup's header text is what never matches,
  even though accepting the completion inserts text), not a Studio functional
  regression: INCIERTO, open question for the Studio owner.
- **Q5 experiment** (run 50987795827): a minimal job that mirrors the owner's
  matrix job - gh-actions-lua 5.4, the same pinned lua-language-server 3.19.4,
  clangd, a real git checkout of `53d9671`, no preceding steps - passes the E2E
  **3/3** (exit 0), while the long g11 job fails 3/3 on the same assertion. The
  failure therefore depends on the surrounding job (state or latency left by
  earlier steps), not on Studio's functionality.
- The two experiments differ in many factors, so a Studio UI race under load is
  not excluded and the exact interfering factor is not identified. The
  regression test is kept; the item is a documented limitation with an open
  question for the Studio owner, not a proven blocker.

## QA-022 - `__eq` is not tried on the first operand (medium)

Component: LuaNC equality. Commit: LuaNC `e0860e2` (run 50893984444).

```lua
local a = setmetatable({}, { __eq = function() return true end })
local b = setmetatable({}, { __eq = function() return true end })
print(a == b, a == a)
```

- Expected (PUC 5.4.9): `true	true`. For tables that are not primitively
  equal, Lua tries `__eq` on the first operand and then on the second; the two
  metatables need not be identical.
- Observed: `false	true`.
- Regression test: `quality/repro/cases/QA-022.lua`; first seen in
  `04_meta` (line 24) once QA-001 stopped aborting the file.
- Recommendation: look `__eq` up on the first operand, then the second.

## QA-023 - official `closure.lua` exceeds 120 s natively (high)

Component: LuaNC runtime/compiler. Commit: LuaNC `e0860e2`, official suite.

- Expected: the file finishes; PUC Lua passes it in seconds.
- Observed: native run exceeded the 120 s timeout (`TIMEOUT`, not a wrong
  result).
- Impact: possible hang or pathological slowdown; blocks that official file.
- Reproduce in CI: `lua5.4 quality/oracle/run_official.lua --files=closure`.
- Owner: LuaNC agent.

## Re-confirmation

QA-019, QA-020 and QA-021 were reproduced in a second independent run
(`quality-g11-2`, run 50894133684, product `5158159`): the acceptance gate
rejected both runs with the same three product statuses. The G11 evidence
(distribution, terminals, soaks, PTY, Studio, native contract) is in the
`quality-g11-*` artifacts; the gate reads their `.status` files, never the
step's green check mark, because `record.sh` exits 0 by design.

## QA-024 - `string.pack`/`unpack` "B" round-trip fails (medium)

Component: LuaNC string library. Commit: LuaNC `b88f697` (quality-all-3, run
50908284891), official `tpack.lua:41`.

```lua
print(string.unpack("B", string.pack("B", 0xff)))
```

- Expected (PUC 5.4.9): `255	2` (value and next position), so the official
  assertion `unpack("B", pack("B", 0xff)) == 0xff` holds.
- Observed: the official assertion fails; `quality/repro/cases/QA-024.lua`
  records the native values on the next run.
- Owner: LuaNC agent.

## QA-025 - a chunk loaded without env can see the loader's locals (high)

Component: LuaNC Native Dynamic `load`. Commit: LuaNC `b88f697`,
`corpus/dynamic/dyn_06_references.lua`.

```lua
local t = {}
local g = assert(load("t = { replaced = true } return t"))
print(g() ~= t, t.replaced == nil)
```

- Expected (PUC 5.4.9): `true	true` - the loaded chunk uses the global
  environment; assigning `t` does not touch the caller's local.
- Observed: `false	false` - the chunk mutated the caller's local `t`, so the
  loaded function shares the loader's scope/upvalues instead of `_ENV`.
- Impact: a sandboxed `load` can reach the embedding function's locals; this
  is a confinement bug, not only a semantic difference.
- Owner: LuaNC agent.
- Related observation (not a separate ID): an error in a loaded string chunk
  is reported with the outer file path instead of `[string "..."]`
  (`dyn_02_load_error`).

## QA-026 - native Studio start text never rendered in the PTY suite (medium)

Component: LuaNC-compiled Studio. Commit: LuaNC `b88f697`, run 50908284891.

- Command: `pty_apps.py --native ... --app studio` (LuaNC's own suite).
- Observed: `FAIL studio (native): start text 'Studio' never rendered`; the
  other five apps passed in the same run.
- Impact: either a startup regression or a timing limit of the harness.
  Repeat before concluding: `quality/scripts/record.sh` keeps the status, and
  a repeated pass would reclassify it as a flake, not a fix.
- Owner: LuaNC agent.

## Update after a later LuaNC tip (standard run 50918842467)

- QA-013 (`gsub` empty match) is **corrected**: the case passes at
  `-O0/-O1/-O2`; it was removed from the XFAIL baseline and is mandatory.
- QA-024 ("B" pack/unpack round-trip) is **corrected**: the native output now
  equals PUC (`255	2`); promoted to mandatory. The official `tpack` file must
  be re-run to confirm the suite-level assertion.
- QA-003 is still flaky and QA-022 still fails.
- Official suite: `pm` now fails at line 193 instead of 184; the baseline
  records the new signature (`fail:pm:193`). No other file changed status.

## QA-027 - `<=` does not fall back to `__lt` (medium)

Component: LuaNC comparison metamethods. Commit: latest LuaNC tip (standard
run 50920971154), corpus `04_meta` case `le.fallback`.

```lua
local mt = { __lt = function(a, b) return a.v < b.v end }
local x, y = setmetatable({ v = 1 }, mt), setmetatable({ v = 2 }, mt)
print(x <= y, y <= x)
```

- Expected (PUC 5.4.9): `true	false` - with no `__le`, `a <= b` is evaluated as
  `not (b < a)`.
- Observed: a runtime error instead.
- Regression test: `quality/corpus/valid/04_meta.lua` (line 28 of the oracle
  output), tracked in the baseline with signature `line 28`.
- Owner: LuaNC agent.

## Re-confirmation at the integration tip

Run `quality-g11-3` (50921154187) at product `5019548` / LuaNC `84983ea`:

- **QA-019 is corrected**: the TermLib suite passes (the resolver test is
  green).
- **QA-020 re-confirmed**: `contract native, interpreters masked: FAIL
  (20 passed, 2 failed; expected 22 checks)` - `package app runs`,
  `package modules load`.
- **QA-021 re-confirmed**: `FAIL completion dialog opened`,
  `FAIL diagnostics dialog opened`.
- Native distribution, real terminals, bounded soaks, PTY audit and the
  integrated-LuaNC corpus all pass.

So the integrated candidate is blocked by QA-020 and QA-021 only.

## Q3 re-check at the G13 tip (product `f2c28b7`, LuaNC `b712999`)

Run `quality-g11-4` (50938239609), pinned by `quality/pins/g11.pin`:

- **QA-019 CORRECTED**: the TermLib suite passes at `f2c28b7`.
- **QA-020 re-confirmed, now with two symptoms**: in the masked-interpreter
  modality the native CLI fails to find its runtime headers
  (`/tmp/luanc-.../unit0.c:2:10: fatal error: luanc_rt.h: No such file or
  directory`) and the launcher probe fails with exit 127. The same two lines
  appear in the product's own `Native LuaMake contract` job, so this is not a
  lab artifact.
- **Native distribution re-confirmed**: after relocation, the C project
  phase fails with `error: the native module was built with a different
  LuaNC runtime than this host` - reproduced independently of the product's
  `Native distribution restore and use` job.
- **QA-021 PARTIAL in the clean harness**: with the pinned commit as a git
  checkout and clangd installed (run 50945128586), the diagnostics dialog
  passes and so do the git panel, diff, multi-cursor, search, run/cancel and
  clean exit; only `completion dialog opened` still fails (the completion text
  is inserted into the buffer). The product's own repeated job (10 sequential
  runs) is green at this commit, so this single check is INCIERTO - a
  load-sensitive assertion, not a confirmed regression. The earlier red run
  also failed the git/diff/diagnostics checks because the snapshot had no
  `.git` and no clangd; that was a harness gap, now fixed.
- Real terminals, bounded soaks and the TermLib suite pass.

## QA-028 - `ipairs` does not follow `__index` (high)

Component: LuaNC base library (`ipairs`). Commit: LuaNC `b712999`
(standard campaign run 50938705768; corpus `14_tables`, case
`ipairs.metamethod`).

```lua
local t = setmetatable({}, { __index = function(_, i) if i <= 3 then return i * 10 end end })
local out = {}
for i, v in ipairs(t) do out[#out + 1] = i .. "=" .. v end
print(table.concat(out, ","))
```

- Expected (PUC 5.4.9): `1=10,2=20,3=30` - since Lua 5.3 `ipairs` respects
  `__index`.
- Observed: an empty line: the iterator stops at the first raw nil.
- Regression test: `quality/repro/cases/QA-028.lua` and
  `quality/corpus/valid/14_tables.lua`.
- Owner: LuaNC agent.
- **CORRECTED at LuaNC `ff212b4`** (standard run 50964060392): the repro passes
  at O0/O1/O2 and `14_tables` at all four levels; the fix is `84fa711`
  (`lib_ipairsaux` follows `__index` like the reference). Promoted to
  mandatory in both baselines; a regression reopens it as NEW.

## Q3 campaign update (pins: product `f2c28b7`, LuaNC `b712999`)

Executed in run 50938705768 (`standard`, 2026-12-22); the pin file and its
sha256 are in the run's `provenance.md`:

- **CORRECTED**, regression executed and expected result verified, promoted to
  mandatory: QA-004, QA-007, QA-022 (repro at -O0/-O1/-O2) and QA-027 (corpus
  `04_meta`, all levels).
- **QA-003**: the repro passed at -O0/-O1/-O2 in this run, but it is
  historically nondeterministic; it stays in the baseline until the
  50x-per-level rate is zero.
- **QA-028 registered**: `ipairs` ignores `__index` (previously an
  unregistered known corpus failure).
- Official suite: `strings` progressed to line 201 (a strict-AOT `load`
  boundary) and `utf8` now aborts with signal 6. Both are triaged in the Q3
  official matrix; the crash is not a contract boundary.

## QA-029 - official `utf8.lua` aborts with a stack smash (critical)

Component: LuaNC runtime. Commit: LuaNC `b712999`. Official adapter, runs
50938705768 and 50941121718 (pinned by `quality/pins/standard.pin`).

- Command: `lua5.4 quality/oracle/run_official.lua --files=utf8` (or any
  standard campaign; the file is in the default set).
- Observed: `signal 6: *** stack smashing detected ***: terminated Aborted
  (core dumped)` - a buffer overflow with a corrupted canary, not an
  assertion. The historical baseline had `utf8 FAIL fail:utf8:13`.
- Static context (not a root cause): `b712999` changes `lnc_setlist` to nil
  `n` consumed values (`luanc_rt.c:1653`) and `utf8.len`'s loop bound
  (`luanc_lib.c`). Both are write/loop-bound changes; the SETLIST write goes
  through the caller's stack slots.
- Impact: memory corruption in a valid Lua program. Blocks acceptance.
- Owner: LuaNC agent. Recommendation: run the file under ASan/UBSan (the
  luanc sanitizer job) to get the exact overflow site, and check the SETLIST
  batch size against the allocated slots for the variable-count case.
- **Q4: the overflow site is named** (deep run 50972873895, sanitized official
  campaign at `ff212b4`): UBSan reports
  `luanc_lib.c:2200:22: runtime error: index 8 out of bounds for type 'char [8]'`
  in `lib_utf8_char`. The function writes up to four bytes per argument into a
  fixed `char buf[8]` without checking the remaining capacity, so any call
  whose arguments encode to more than eight bytes (the official `utf8.lua`
  does) overflows the stack buffer - the stack smash is this write.
  Reproduce: `LUANC_CFLAGS="-fsanitize=address,undefined" lua5.4
  quality/oracle/run_official.lua --files=utf8`.

Static pointer for QA-028 (not a fix): `lib_ipairsaux`
(`compiler/src/luanc/backend/c/runtime/luanc_lib.c:248`) uses `lnc_rawget`
for tables, which bypasses `__index`; the reference `ipairsaux` uses
`lua_geti`, which honours metamethods.

## QA-030 - relocated native distribution refuses its own modules (high)

Component: Native Dynamic module identity in the installed distribution.
Revision: product `f2c28b7` (the failure predates it: also at `5019548`).

- Command: `sh tools/dist_native_check.sh` (lab g11 runs 50938239609 and
  50945128586; the product's own `Native distribution restore and use` job in
  G10 integration run 50929663329).
- Expected: the relocated prefix compiles and runs a C project with every
  interpreter masked.
- Observed: after install, upgrade, rollback and relocation, the C project
  phase fails with `error: the native module was built with a different LuaNC
  runtime than this host` (`luanc_rt.c`, the `lnc_dynruntime` signature
  check). The module and the host both come from the same installed package,
  so the identity check refuses a package that was merely moved.
- Root cause: not determined by the lab (no compile on the host). The runtime
  signature is a content hash of the runtime sources; a relocated prefix must
  not change it, so the likely causes are a stale dynamic cache or a compiler
  resolved from a different tree.
- Owner: TermLib/LuaMake agent.
- **CORRECTED at `53d9671`** (g11 run 50964079619): `G11 native distribution:
  restore, relocate, use, uninstall` exits 0 (install, upgrade, rollback,
  relocation, use without an interpreter, uninstall). `d7f9de0` explains the
  earlier failure: the distribution test deleted the first file `find share`
  returned as "the file the new version no longer ships", which could be a C
  runtime source - the upgraded prefix then rightly refused its modules. The
  runtime identity check was working; the test was corrupting the install. The
  orphan is now the Lua installer script. Promoted to mandatory: a regression
  reopens it.

## Q4 campaign update (pins: product `53d9671`, LuaNC `ff212b4`, Interop `9e300d8`)

Executed 2026-12-22 in runs 50964060392 (standard), 50964079619 and
50967041295 (g11, the second with three Studio attempts) and 50964558638
(deep/all, both official modes); each provenance records its pin file and
sha256.

- **QA-028 CORRECTED at `ff212b4`** (`84fa711`): repro passes at O0/O1/O2 and
  `14_tables` at all four levels. Promoted to mandatory.
- **QA-030 CORRECTED at `53d9671`**: the whole native distribution lifecycle
  is green; the earlier failure was the distribution test deleting a live
  runtime file (`d7f9de0`).
- **QA-020 PARTIAL at `53d9671`**: four contract modalities pass 22/22 with
  interpreters masked (`ab492ba`), the launcher probe still invokes an
  interpreter (exit 99).
- **QA-021 INCIERTO at `53d9671`**: 3/3 lab attempts fail only
  `completion dialog opened` (the popup header text), while completion inserts
  text and every other check passes; the product's matrix and 10x jobs are
  green at the same commit with the same pinned lua-language-server and clangd.
- **QA-029 CONFIRMED again at `ff212b4`**: official `utf8.lua` crashes with
  the stack smash in both modes (strict and Native Dynamic). None of the six
  new LuaNC commits touches `lnc_setlist` or `utf8.len`.
- **QA-023 CONFIRMED**: `closure.lua` still times out in both modes (120 s).
- **QA-026 CONFIRMED**: native Studio PTY still fails; the other five
  applications pass. The product's own `luanc` PR run at `53d9671` also failed
  the native-vs-reference PTY job on Notes visual equivalence; the lab's
  `luanc-pty-notes` passed, so that one did not reproduce.
- **QA-003 still intermittent**: the 50x-per-level campaign passed again
  (3 levels x 50 repeats, all OK: `reports/repro-qa003-50964558638.json`), but
  the standard corpus saw `06_coroutines` fail at three of four levels in one
  run and pass in another. One green campaign is not a zero rate; it stays
  baselined.
- **QA-025 open**: the Native Dynamic corpus still fails `dyn_06_references`
  (`reassign false false`; a chunk loaded without env sees the loader's
  local). `dyn_02_load_error` is a chunk-name diagnostic difference, now in
  `quality/baseline-dynamic.txt` with its reason.

## QA-031 - `buf_add` passes a null destination to `memcpy` (low)

Component: LuaNC pattern library (`luanc_pattern.c:56`). Commit: LuaNC
`ff212b4`, found by the sanitized official campaign (deep run 50972873895,
UBSan `pm`).

- Observed: `runtime error: null pointer passed as argument 1, which is
  declared to never be null` in `buf_add`: `buf_grow` leaves `b->data` NULL
  when the capacity needed is zero, and `memcpy(NULL, s, 0)` is undefined
  behaviour even with a zero length.
- Impact: no crash observed; undefined behaviour in a valid program. The
  reference avoids it by writing only when `n > 0`.
- Owner: LuaNC agent. Fix: return early when `n == 0` (or never call
  `memcpy` with a null destination).

## QA-032 - `ipairs` counter overflows at `math.maxinteger` (low)

Component: LuaNC base library (`luanc_lib.c:257`, `lib_ipairsaux`; the original entry said :253, the executed UBSan report names :257). Commit:
LuaNC `ff212b4`, found by the sanitized official campaign (deep run
50972873895, UBSan `nextvar`).

- Observed: `runtime error: signed integer overflow: 9223372036854775807 + 1
  cannot be represented in type 'long int'` on `i++`.
- Impact: undefined behaviour with a table indexed at `math.maxinteger`; the
  reference uses unsigned arithmetic for this increment.
- Owner: LuaNC agent. Fix: increment as unsigned (like `luaL_intop`).

## QA-033 - heap-use-after-free in the table hash path (high)

Component: LuaNC runtime (`luanc_rt.c`). Observed at Interop `f618c79`
(luanc-interop ASan job 157367722679, lume suite), which merged LuaNC
`fc7481b`.

- Observed: `AddressSanitizer: heap-use-after-free`, a 4-byte READ in
  `lnc_hashvalue` (`luanc_rt.c:890`) from `lnc_table_find` -> `lnc_table_hashset`
  -> `lnc_rawset_body` -> `lnc_rawset` -> `lnc_settable` -> `lnc_setfield`.
- Impact: memory corruption under a pure-Lua library; blocks acceptance even
  though LuaNC's own sanitizer job may not run this suite.
- Owner: LuaNC runtime agent. The same runtime code is in LuaNC `3f243c7`
  (the Interop branch merged `fc7481b`, an ancestor of it); not re-executed
  there by this lab.
- Q6.0 at Interop `249a03a`: the *ASan + UBSan + GC stress* job is green
  (run 50991667443) and `7c5a79e` keeps the C-array call values rooted across
  the whole call in `lnc_call`, which is the use-after-free class reported
  here. Status: FIX OBSERVED in the owner's ASan job; the lab has not
  re-executed it (no interop campaign runs while the tip is red), so it is not
  a correction yet. Evidence:
  `q6-evidence/interop-249a03a-static.txt`.

## QA-034 - the LOVE build script is committed without the executable bit (medium, packaging)

Component: Interop LOVE Native tooling. Revision: Interop `f618c79`.

- Observed in the owner's CI (luanc-interop job 157367722633):
  `compiler/interop/love/ci_love_native.sh: line 52:
  .../love_native_build.sh: Permission denied` -> exit 126. `git ls-tree`
  shows mode `100644` for `compiler/interop/love/love_native_build.sh`,
  introduced by `5049515`.
- Impact: the LOVE job cannot start; a consumer of the tree hits the same.
- Owner: Interop agent. Fix: commit the mode change (`chmod +x`).
- Q6.0 at Interop `249a03a`: FIXED IN THE SOURCE (not re-executed) - `git ls-tree` shows
  `100755` and `05a3ff6` also invokes the script through bash. The LOVE job at
  `249a03a` still fails, but at L3 (threads: "native run 2 did not exit
  cleanly"), no longer at the permission. Re-execute at the next green interop
  campaign. Evidence: `q6-evidence/interop-249a03a-static.txt`.

## QA-035 - official coroutine.lua segfaults (critical)

Component: LuaNC runtime. Observed at LuaNC G9 `592640c` (product `dede078`).

- Observed: official `coroutine.lua` exits with **signal 11 (Segmentation
  fault)** in strict AOT and in Native Dynamic (Q6 deep run 51002685106,
  `official-all-strict.json` / `official-all-dynamic.json`), and in the G13
  campaign (51002739077, strict). Three independent runs.
- Not reproduced under ASan/UBSan: the focused run 51008222593 fails at the
  KNOWN `coroutine.lua:238` (`attempt to index a nil value`) instead. ASan
  changes the allocator and timing, so this is a masked crash, not a refuted
  one; **the site is not named**.
- Impact: a crash in the runtime on a pure-Lua official test; blocking.
- Owner: LuaNC runtime agent. Next step: a GC-stress/valgrind run of the same
  file (the crash is memory-related and intermittent).

## QA-036 - official calls.lua segfaults in Native Dynamic (critical)

Component: LuaNC runtime. Observed at LuaNC G9 `592640c` (product `dede078`).

- Observed: official `calls.lua` exits with **signal 11** in Native Dynamic
  (Q6 deep run 51002685106, `official-all-dynamic.json`); in strict mode the
  same file is the KNOWN `calls.lua:80` failure. Site not named.
- Impact: a crash in the run-time chunk path; blocking for Native Dynamic.
- Owner: LuaNC runtime agent.
