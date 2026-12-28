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
the VM stack, frame, and root state before being rethrown. This constructor
accepts serialized bytes only; it is not a source compiler or a usable `load`
implementation.

The current fixture format has a fixed header (`LNCIR1`, register and constant
counts, instruction count), tagged constants, then fixed-width instructions.
The C entry point validates the complete program before execution, including
constant sizes, opcodes, registers, return ranges, and both conditional branch
targets. It roots its register window and environment in the existing
`lnc_state`, enforces a step limit, and supports constant/move, numeric and
comparison operations, environment reads/writes, branches, scrubs, and fixed
returns. Unsupported opcodes are rejected.

`run_jit_backend_tests.lua` serializes a lowered fixture once and calls this C
runtime directly in two independent states. It compares branch, environment,
and integer-division results with PUC Lua 5.4.9. That test command builds its
native test harness, but dynamic evaluation itself does not invoke a compiler,
create a shared object, or use a temporary native module.

This is an experimental subset, not a general interpreter, compatibility
claim, or security sandbox. It does not provide source/binary loading, Lua
function calls, tables beyond environment field access, coroutines, or a
capability/resource policy. `LNC_LOAD_INTERPRETER` remains rejected until a
separate supported runtime-loading contract is implemented.
