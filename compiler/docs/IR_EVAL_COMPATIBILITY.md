# Experimental LNCIR1 interpreter compatibility

This matrix describes the opt-in in-process LNCIR1 interpreter's bounded tested surface. It is not a full Lua 5.4 compatibility claim and does not describe a security sandbox. The default Native Dynamic loader, strict AOT mode, and opt-in tiered JIT are separate policies. The interpreter does not silently compile unsupported loaded code as native code; JIT promotion is separately gated to the existing eligible subset.

| Lua behavior | Status in the tested subset | Bounds and notes |
|---|---|---|
| Fixed-result calls and returns | Supported | Fixed return windows are bounded; nil padding follows the caller's requested result count. |
| Fixed parameters with `...` | Supported | Missing fixed arguments nil-pad; only actual arguments after the fixed prefix are forwarded. |
| Open `...` as a final return, call-argument, or table-list suffix | Supported in recognized lowered shapes | At most 16 forwarded values; parentheses request one result. Fixed prefix and positional table-list bounds remain enforced. |
| Open varargs in a non-tail call with fixed result count | Supported | `CALLVARARGS` supports 0–8 fixed results and at most 16 total arguments. |
| `outer(prefix, inner(inner_prefix, ...))` in final returned-call composition | Supported | Added `CALLTAILVARARGSCALL` and `CALLTAILVARARGSCALLRETURN`; combined argument capacity is 16, each fixed prefix is at most 15, fixed parameter offset at most 1023. Inner effects have already happened if the returned count is too large; the outer call is then rejected before invocation. |
| Adjacent open-result calls in argument, assignment, return, and table-list contexts | Supported in validated bounded shapes | The short-lived top window composes nested calls, fixed-result assignments, multi-result return suffixes, and table-list suffixes. At most 16 dynamic values; call fixed prefixes are at most 15, table-list fixed prefixes at most 49, and fixed call results at most 8. Parentheses still adjust a call to one result. |
| Arbitrary open result in discarded/non-final expressions or separated by another instruction | Unsupported | Loader rejects unsupported IR before loaded code executes; open windows cannot remain live across unrelated operations. |
| General variable-top register semantics, unrestricted open-result chains, general tail calls, arbitrary callable objects | Unsupported | The serialized top window is local to validated adjacent consumers; this is not a general Lua stack-top implementation or an optimized Lua `TAILCALL` claim. |
| Closures, tables, arithmetic, branches, explicit environment access | Supported only for implemented/validated IR operations | This matrix does not imply every Lua operation, metamethod, library, or resource behavior is implemented. |

## Shared PUC and generated-host fixture

`tests/fixtures/ir_event_open_results.lua` is read as the PUC Lua 5.4.9 oracle source and is also passed verbatim to the generated host under explicit interpreter and JIT policies. Its `event()` returns `"coin", nil, 7, nil`; `emit(...)` records evaluation order and returns `table.pack(...)`. The shared fixture covers an expanded final call argument, a parenthesized one-result call, a call expanded in first-argument position, fixed-result assignment, table-list suffix, and a nested three-level call/return suffix. The exact expected summary from both PUC and generated host is `6;5:pickup:coin:_:7:_;2:pickup:coin;2:coin:pickup;5:assignment:coin:_:7:_;6:table-prefix:table:coin:_:7:_;7:pickup:middle:inner:coin:_:7:_`. The latest local normal generated-host run printed that summary and exited 0.

The generated-host gate additionally checks C interpreter closure identity, independent explicit environments, zero results and nil holes in nested calls, assignments, returns, and table-list suffixes, the 16-value argument boundary, overflow rejection before the outer callback (with inner effects retained), and recovery after a protected error. The focused C vararg harness also checks the common top-window bytecode path directly and rejects a malformed consumer before either C callback runs. Its limited-environment probe dynamically loads `mark('before'); local n=hidden_game_api(); mark('after'); return n`; loading runs no source effects, invocation records `before`, the missing environment key errors, `after` is absent, and a same-named host global sentinel is not called. This demonstrates explicit-environment lookup behavior for this probe, not isolation from host capabilities or a sandbox.

## Qualification boundary

The compatibility claims above must be paired with the exact source SHA and test logs. x64 and ARM64 Bionic PRoot results from earlier branch heads do not automatically qualify later commits. PRoot evidence is userspace execution on the named runner, not physical-device or kernel-isolation evidence.
