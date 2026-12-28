# Experimental lowered-IR evaluator subsets

## Host evaluator prototype

`luanc.ir.eval_subset` is an isolated evaluator that runs lowered LuaNC IR
inside the Lua process running the compiler. It handles one root function,
numeric constants and arithmetic, basic comparisons/truth tests, environment
field reads/writes, branches/jumps, register scrubs, and fixed-result returns.
Its step limit bounds accidental infinite loops. Unsupported instructions,
nested functions, and nonnumeric arithmetic fail with explicit errors.

This proves a small IR execution path and provides an oracle-backed test seam;
it is not a LuaNC runtime backend. It uses the host Lua process's values and
tables, not `lnc_value`, the C runtime heap, native closures, or runtime
coroutines. It does not execute project-loaded code inside a generated program.

## Experimental C runtime evaluator

`lnc_ir_eval_subset` is compiled only when `LNC_EXPERIMENTAL_IR_INTERP` is
defined. The focused JIT harness enables it directly and calls the C runtime
entry point with a serialized `LNCIR1` program; normal runtime builds do not
define this macro. The strict AOT build therefore contains no interpreter
dispatch. This test-only entry point is not connected to `load`, `loadfile`,
`dofile`, `require`, or `LNC_LOAD_INTERPRETER`.

`lnc_ir_new_closure` copies serialized bytes into a runtime string and captures
that immutable bytecode and its environment in GC-managed closure upvalues.
Calling the closure executes the same subset. Protected runtime errors restore
the VM stack, frame, and root state before being rethrown. The C constructor
accepts serialized bytes only.

In an experimental dynamic build, the embedded x64 fast frontend also exposes
`load-ir`. The runtime's `load` path requests that operation and receives
LNCIR1 bytes instead of a native-code blob. The serializer rejects multiple
functions and unsupported lowered instructions. The runtime validates the
entire payload before returning the closure, so malformed programs fail at
load time. Binary chunks are rejected by this policy. The generated dynamic
host is opted in at build time with `LUANC_EXPERIMENTAL_IR_INTERP=1` and at
run time with `LUANC_LOAD_POLICY=interpreter`; normal native loading remains
the default and strict AOT does not compile this dispatch.

The current fixture format has a fixed header (`LNCIR1`, register and constant
counts, instruction count), tagged constants, then fixed-width instructions.
The C entry point validates the complete program before execution, including
constant sizes, opcodes, registers, return ranges, and both conditional branch
targets. It roots its register window and environment in the existing
`lnc_state`, enforces a step limit, and supports constant/move, numeric and
comparison operations, environment reads/writes, branches, scrubs, and fixed
returns. Table creation and field/index reads and writes use the existing
runtime table primitives. CALL is supported only with statically fixed
argument/result counts (at most 16 arguments and 8 results), using the
existing state-local `lnc_call` path. Variable-result calls and TAILCALL are
rejected during serialization. Unsupported opcodes are rejected.

`run_jit_backend_tests.lua` tests two states, branch and environment behavior,
exact integer division, repeated calls, and protected runtime errors against
PUC Lua 5.4.9. `run_ir_load_tests.lua` exercises actual `load()` calls in a
generated dynamic executable, including table construction, field/index
updates, fixed-arity C closure calls with 0/1/2 results, pcall recovery from a
C error, empty explicit-environment lookup, and rejection of callable objects.
It verifies unsupported/tail-call source is rejected before effects and
checks that loaded scripts do not invoke the CLI/CC wrappers or create
chunk-cache shared objects.

This is an experimental subset, not a general interpreter, compatibility
claim, or security sandbox. It does not support binary chunks, nested
functions, variable-result or tail calls, callable-object behavior,
coroutines, or a capability/resource policy. A loaded function can call only
closure values exposed in its explicit environment; this is API selection,
not a security boundary. Native is still the default policy. The
interpreter policy is accepted only by the explicitly opted-in experimental
dynamic build.
