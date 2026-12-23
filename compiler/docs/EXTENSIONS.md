# Extensions and the C interface - coordination contract

Status: experimental (branch `feat/lua-native-compiler`). This page is the
agreed surface between three owners and describes what exists **today** and
what is proposed next; nothing here is a stable public API. Changing an
agreed item needs a `D-###` decision in `decisions.md`, this page updated,
and an ABI bump when it is incompatible.

Owners:

- **LuaNC** (this branch): runtime internals, the `lnc_*` headers, ABI
  strings, cache identity, code generation.
- **Interop**: the C API, general userdata, native modules and C libraries,
  LÖVE as a later experimental target.
- **Quality Lab**: adversarial regressions; it reports and tests, it does
  not change the runtime.

## 1. What exists today

- `lnc_value`: a 16-byte tagged value (`luanc_rt.h`). Tags are internal;
  the layout is part of the ABI.
- C functions: `lnc_cfn` (no upvalues) and `lnc_cfn_up` (a C closure with
  upvalues); libraries register them with `lnc_setfunc` / `lnc_setfield`.
- Module registry: `package.preload` and `package.loaded` are the real
  tables `require` uses (`S->modules`, `S->loaded`); generated units call
  `lnc_register_module`.
- Userdata: `lnc_file` (`FILE*`) is the only userdata type today, with a
  metatable for its methods and `__gc`/`__close`.
- Native Dynamic ABI (`luanc-dynamic-5`): a shared module exports
  `lnc_dynabi()`, `lnc_dynruntime()`, `lnc_dyninit()` and `lnc_dynopen()`;
  the host executable exports the runtime symbols. Modules are linked with
  `-Bsymbolic`.
- Errors: `lnc_error` raises an arbitrary value; `lnc_runtime_error` formats
  a message with the current source location; `lnc_pcall`/`lnc_xpcall` are
  the protected boundaries.
- GC: `lnc_gcnew` for managed objects, root stacks (`lnc_pushroot`,
  `lnc_addroot`), `__gc` finalizers.
- State: `lnc_newstate`/`lnc_closestate`, the globals table, `io_input`
  and `io_output`.

## 2. Extension points proposed for Interop

Names and semantics to agree on before implementing (Interop owns the
implementation; LuaNC wires it into the runtime):

```c
/* General userdata: a GC-managed block with a metatable. */
void *lnc_newuserdata(lnc_state *S, size_t size);   /* returns the block */
void *lnc_touserdata(lnc_state *S, lnc_value v);     /* NULL if not userdata */
lnc_value lnc_getmetatable(lnc_state *S, lnc_value v);
void lnc_setmetatable(lnc_state *S, lnc_value v, lnc_value mt);

/* Native C modules: the equivalent of package.loadlib. */
int lnc_loadlib(lnc_state *S, const char *path, const char *init,
                lnc_value *out);  /* 0 on success, error value in out */
```

Rules agreed for these:

- Userdata is a GC object; its metatable is an ordinary table; `__gc` runs
  once at collection; `__close` participates in `<close>` like any value.
- There is **no** PUC `lua_State` compatibility claim: a C module written
  for PUC Lua needs a compatibility layer that does not exist (D-015).
- The `lnc_value` layout, the tag values and the `lnc_cfn` signature are
  frozen within an ABI string. A change bumps `DYNABI` (`emit.lua`) and
  with it the runtime signature.
- G8 added two internal `lnc_state` fields (`gc_mode` and `gc_stepmul`, for
  `collectgarbage`); the public header is part of the runtime signature and
  `DYNABI` moved to `luanc-dynamic-4`, so a module built before the change
  is refused instead of mixing layouts.
- Every runtime export a dynamic module can call is covered by the runtime
  signature hash, and the dynamic cache refuses a module built by another
  runtime or ABI (already tested in `run_dynamic_cache_tests.lua`).
- A C extension is a plain shared object exporting `lnc_*` functions; a
  Lua module is the `lnc_dyn*` interface. Static libraries are the same
  objects linked into the executable (D-015).

## 3. Quality Lab regression intake

- A regression arrives either as a differential program
  (`compiler/tests/differential/`, compared byte for byte with the
  reference: stdout and exit code) or as a focused unit test
  (`compiler/tests/test_*.lua`). It is named by symptom, not by fix.
- Priority: semantic errors first, then memory corruption and safety,
  then cosmetic differences.
- A confirmed regression is fixed here with the corpus entry committed
  first: it must fail before the fix and pass after it.
- Memory reports come with sanitizer evidence (ASan/UBSan job) and, for
  root bugs, a `LUANC_GCSTRESS=N` reproduction.

## 4. Coordination rules

| Change | Owner | Required |
| --- | --- | --- |
| Runtime internals, code generation | LuaNC | tests + differential + STATUS |
| C API, userdata, loadlib, LÖVE | Interop | this page + D decision |
| New adversarial tests | Quality Lab | corpus entry + report |
| Incompatible ABI change | whoever needs it | D decision, `DYNABI` bump, contract tests |
| LuaMake / TermLib behaviour | the TermLib owners | `docs/ECOSYSTEM.md` |

The dynamic cache is the compatibility boundary: a module built against a
different runtime signature is refused with a clear error instead of being
loaded, so an ABI change can never silently mix incompatible objects.
