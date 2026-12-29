# Experimental LNCIR1 interpreter compatibility

This matrix describes the opt-in in-process LNCIR1 interpreter's bounded tested surface. It is not a full Lua 5.4 compatibility claim and does not describe a security sandbox. The default Native Dynamic loader, strict AOT mode, and opt-in tiered JIT are separate policies. The interpreter does not silently compile unsupported loaded code as native code; JIT promotion is separately gated to the existing eligible subset.

| Lua behavior | Status in the tested subset | Bounds and notes |
|---|---|---|
| Fixed-result calls and returns | Supported | Fixed return windows are bounded; nil padding follows the caller's requested result count. |
| Fixed parameters with `...` | Supported | Missing fixed arguments nil-pad; only actual arguments after the fixed prefix are forwarded. |
| Open `...` as a final return, call-argument, or table-list suffix | Supported in recognized lowered shapes | At most 16 forwarded values; parentheses request one result. Fixed prefix and positional table-list bounds remain enforced. |
| Open varargs in a non-tail call with fixed result count | Supported | `CALLVARARGS` supports 0–8 fixed results and at most 16 total arguments. |
| `outer(prefix, inner(inner_prefix, ...))` in final returned-call composition | Supported | Added `CALLTAILVARARGSCALL` and `CALLTAILVARARGSCALLRETURN`; combined argument capacity is 16, each fixed prefix is at most 15, fixed parameter offset at most 1023. Inner effects have already happened if the returned count is too large; the outer call is then rejected before invocation. |
| Final open-result table-list call suffix | Supported in a bounded shape | Uses the existing `SETLISTCALL` path; not arbitrary open-result table construction or multiple open suffixes. |
| Arbitrary open result in assignment, discarded/non-final expressions, or general call argument lists | Unsupported unless one of the rows above matches | Loader rejects unsupported IR before loaded code executes. |
| General variable-top register semantics, multiple nested open-result suffixes, general tail calls, arbitrary callable objects | Unsupported | No general dynamic-top model or optimized Lua `TAILCALL` is claimed. |
| Closures, tables, arithmetic, branches, explicit environment access | Supported only for implemented/validated IR operations | This matrix does not imply every Lua operation, metamethod, library, or resource behavior is implemented. |

## Shared PUC and generated-host fixture

`tests/fixtures/ir_event_open_results.lua` is read as the PUC Lua 5.4.9 oracle source and is also passed verbatim to the generated host under explicit interpreter and JIT policies. Its `event()` returns `"coin", nil, 7, nil`; `emit(...)` records evaluation order and returns `table.pack(...)`. Expected packed observations are `5:pickup:coin:nil:7:nil` for `emit("pickup", event())`, `2:pickup:coin` for `emit("pickup", (event()))`, and `2:coin:pickup` for `emit(event(), "pickup")`. The fixture also checks that the event counter advances before the emit counter. A final normal generated-host invocation reported `LNC_EVENT_RESULT 3;5:pickup:_:7:_;2:pickup:coin;2:coin:pickup` and exited 0.

The generated-host gate additionally checks C interpreter closure identity, independent explicit environments, zero results and nil holes in the composed returned call, the 16-value argument boundary, overflow rejection before the outer callback (with inner effects retained), and recovery after a protected error. Its limited-environment probe dynamically loads `mark('before'); local n=hidden_game_api(); mark('after'); return n`; loading runs no source effects, invocation records `before`, the missing environment key errors, `after` is absent, and a same-named host global sentinel is not called. This demonstrates explicit-environment lookup behavior for this probe, not isolation from host capabilities or a sandbox.

## Qualification boundary

The compatibility claims above must be paired with the exact source SHA and test logs. x64 and ARM64 Bionic PRoot results from earlier branch heads do not automatically qualify later commits. PRoot evidence is userspace execution on the named runner, not physical-device or kernel-isolation evidence.
