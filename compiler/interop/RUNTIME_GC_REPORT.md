# Runtime GC defects found with `LUANC_GCSTRESS=1` and ASan

Status: three defects reproduced, root-caused and fixed in this branch
(commit `923c174` plus the `lnc_pcall` fix in `5164e18`).  This report is
addressed to the LuaNC runtime owner and to Quality Lab.  The runtime owner
cherry-picked the runtime part as `675f7ae` on `feat/lua-native-compiler`,
and the Interop branch merged that branch in I3: the two runtimes have
converged (the SDK-only part stays here).  The integration contract is
`INTEGRATION.md`.

## Reproduction

Minimal program (no Interop, no native module):

```sh
# compiler/examples/hello.lua
mkdir -p /tmp/opencode/gcstress
LUANC_CFLAGS="-g -fsanitize=address" \
  lua5.4 compiler/tools/luanc.lua compile compiler/examples/hello.lua \
    -o /tmp/opencode/gcstress/hello
ASAN_OPTIONS=detect_leaks=0 LUANC_GCSTRESS=1 /tmp/opencode/gcstress/hello
```

Affected commits: reproduced at the G6 checkpoint `82073ee` and, for the
first defect, already reported at G5 `34a754e` in the I1 handoff.  It is a
runtime defect, not an Interop one: the program uses no native module.

## Defect 1 - unrooted temporaries in `lnc_openlibs`

ASan summary:

```
ERROR: AddressSanitizer: heap-use-after-free
READ of size 1 ... in lnc_markobj luanc_rt.c:84
  lnc_markvalue -> lnc_propagate:222 -> lnc_fullgc:414 -> lnc_checkgc:539
  -> lnc_newcclosure:1183 -> lnc_openlibs luanc_lib.c:2292
freed by: lnc_memfree <- lnc_freestr <- lnc_fullgc:484 <- lnc_checkgc
  <- lnc_newstr <- lnc_newstr_c <- lnc_openlibs:2291
```

`lnc_rawset(S, file_mt, lnc_newstr_c(S, "__tostring"), lnc_newcclosure(...))`
evaluates the string first; the closure allocation triggers a collection
and the string is only referenced by a C temporary, so it is freed and the
dangling key is stored in the metatable.  The next collection crashes
marking it.

Fix: root each temporary while the next one is created (`luanc_lib.c`,
io file metatable block).  The same pattern existed in the SDK's state
holder (`lnc_api.c`, `__gc` closure) and is fixed there too.

## Defect 2 - `lnc_call` collects its own base

After defect 1:

```
ERROR: AddressSanitizer: heap-use-after-free
READ of size 4 ... in lnc_call luanc_rt.c:1348
  -> lnc_callmain:2413 -> main gen.c:85
freed by: lnc_memfree <- lnc_freeclosure <- lnc_fullgc:486
  <- lnc_checkgc <- lnc_newstr <- lnc_newstr_c <- lnc_interop_state:170
allocated by: lnc_mem <- lnc_gcnew <- lnc_newcclosure <- lnc_interop_state:170
```

The generated `main` keeps the main closure in a plain C array:

```c
lnc_value base[2];
base[0] = lnc_newclosure(S, lnc_fn0, 0);
lnc_callmain(S, base, 0, 0);
```

`lnc_call` runs `lnc_checkgc` before any frame exists, and the GC does not
scan C arrays, so the closure is collected.

Fix: root `base[0..nargs]` across that collection in `lnc_call`.

## Defect 3 - `lnc_pcall` overwrites its first result when out aliases args

The C API's `lua_pcallk` passes the same buffer as arguments and output.
`lnc_pcall` called `lnc_call(args, ...)`, which leaves the results at
`args[0..]`, then wrote the status boolean into `out[0]` - destroying the
first result when `out == args`.  Symptom: `pcall` of a function that
returns one value gave the called function instead of its result.

Fix: shift the results up by one (from the end) before writing the status,
in both `lnc_pcall` and `lnc_xpcall`.

## Necessary conditions

- An ASan (or Valgrind) build: without it the dangling read is silent UB.
- A collection between the allocation of the temporary and its first
  store into a reachable container.  `LUANC_GCSTRESS=1` makes that happen;
  the defects were also observed at 2, 5 and 10, while 50 and above often
  pass - a lower stress value is the honest test, not a workaround.
- Nothing about Interop, LÖVE or the host platform is required.

## Verification after the fixes

- `hello.lua` at `GCSTRESS=1` under ASan/UBSan: clean.
- Interop `apitest` (including thread resume, C -> Lua -> C reentrancy and
  a retained callback) at `GCSTRESS=1` under ASan/UBSan: clean.
- `run_tests.lua` 93/93 and `run_differential.lua` 24/24.
- The full interop suite (17 checks, C++ module included) at `GCSTRESS=50`:
  clean, and the same suite under `-fsanitize=address,undefined` with
  `detect_leaks=1`: 17 passed, 0 failed.
- A full-suite run at `GCSTRESS=1` is not practical for the long
  LuaFileSystem suite (every allocation collects: it exceeded 20 minutes),
  so the stress-1 evidence is the small corpus above and the stress-50
  evidence is the long one.

## Open

- A remaining ARM64-only LPeg failure is tracked in `HANDOFF.md` and
  `PORTABILITY.md`; it is not attributed to these defects (it reproduces
  with the fixes applied, only on aarch64/macOS arm64).
