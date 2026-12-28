# Experimental lowered-IR evaluator subset

`luanc.ir.eval_subset` is an isolated evaluator that runs lowered LuaNC IR
inside the Lua process running the compiler. It handles one root function,
numeric constants and arithmetic, basic comparisons/truth tests, environment
field reads/writes, branches/jumps, register scrubs, and fixed-result returns.
Its step limit bounds accidental infinite loops. Unsupported instructions,
nested functions, and nonnumeric arithmetic fail with explicit errors.

This proves a small IR execution path and provides an oracle-backed test seam;
it is not a LuaNC runtime backend. It uses the host Lua process's values and
tables, not `lnc_value`, the C runtime heap, native closures, or runtime
coroutines. It is not selected by `LNC_LOAD_INTERPRETER`, does not execute
project-loaded code inside a generated program, and does not implement Lua
5.4 semantics beyond the listed subset. The public interpreter policy remains
rejected until a same-state runtime evaluator and its ABI, GC, error,
coroutine, and capability contracts are implemented.
