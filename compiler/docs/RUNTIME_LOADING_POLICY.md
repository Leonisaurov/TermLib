# Runtime loading policy (first slice)

LuaNC keeps compile-time execution mode separate from the policy applied by
each `lnc_state` at run time. A strict AOT executable remains strict AOT and
does not gain a loader because this API exists. A Native Dynamic state defaults
to the existing native loader, preserving current behavior.

The C API `lnc_set_load_policy` accepts the runtime code-loading policies.
The policy is stored per state, so
changing one state does not change another. `LNC_LOAD_INTERPRETER` is accepted
only by a supported dynamic build compiled with
`LUANC_EXPERIMENTAL_IR_INTERP=1`; a runtime process opts in with
`LUANC_LOAD_POLICY=interpreter`. Strict AOT builds do not receive the
interpreter dispatch even when the build environment variable is set.
`LNC_LOAD_JIT` is an opt-in IR-first mode on Linux x86-64/AArch64 dynamic
builds with the same experimental flag; `LUANC_LOAD_POLICY=jit` selects it
for newly created states. `lnc_set_load_policy` can select it independently
for an individual state. Native Dynamic remains the default.
Unsupported policies never fall through to native compilation. Disabled policy
is checked at the common `lnc_load_dynamic`
boundary and at public `load`, `loadfile`, `dofile`, and filesystem `require`
searcher entry points. The public guards run before reader callbacks, file
probes, or file reads. Preloaded/static modules remain available.

This first slice is a loader switch, not a security sandbox. In Native mode,
loaded code is native code in the host address space with the host's runtime
capabilities. In Disabled mode, the loader rejects dynamic code, but
this does not remove capabilities that statically compiled code already has.
An `_ENV` table only controls global name lookup; it is not isolation from
native functions, C state, memory exhaustion, or process resources.

## Interpreter and capability roadmap

The current interpreter policy is experimental and supports a narrow source
subset through the embedded fast frontend's `load-ir` dispatch. It serializes
verified lowered IR for a top-level chunk and nested closures through depth eight
to LNCIR1, validates the complete payload
before returning a GC-managed callable closure, and executes it in the same
state and environment. Constant/move, arithmetic/comparison, control-flow,
environment access, ordinary table construction/field/index operations, and
fixed-arity/fixed-result calls are supported. A loaded top-level chunk can
consume a fixed number of its incoming varargs into local/register slots,
with Lua nil padding when fewer arguments are supplied, and truncation after
the requested count. It can also forward incoming varargs only as its final
open return (`return ...` or a fixed prefix followed by `...`). A loaded
chunk may create lexical closures up to eight levels deep. A capture
descriptor refers either to a parent local cell or to an upvalue already owned
by the parent closure, preserving shared mutation across sibling and descendant
closures after each creating frame returns. Fixed arguments are copied into
parameter registers with nil padding when fewer arguments are supplied.
Captured `_ENV` uses the same cell and explicit load environment. Other vararg
forms beyond fixed-count reads, final-return forwarding, and the bounded final
table-list suffix documented below; open-argument expansion outside a final
argument position, general TAILCALL, closure nesting deeper than eight levels,
unsupported operations, and binary chunks are rejected. Open call results are
supported when a fixed-arity call (at most 16 arguments) is the final return
suffix, or when the final argument of a fixed-result outer call has an open
result suffix. For fixed-result outer calls, `outer(prefix, inner())` has a
fixed prefix of at most 15 arguments, an inner call of at most 16 fixed
arguments, at most 16 combined arguments, and at most 8 outer results. Zero
inner results retain the prefix; nil holes remain values. Parentheses retain
Lua's one-result adjustment. A final returned outer call may also use an open final
argument suffix (`return outer(prefix, inner())`). The interpreter evaluates
the inner call, validates its actual result count against the 16-value window,
then invokes the outer call and forwards its actual result count. This preserves
the supported values and return count but does not perform optimized Lua frame
replacement or claim equivalent tail-call hooks/tracebacks. General tail calls
are unsupported.

A table constructor's final positional field may also be a fixed-arity call
with open results (`{ "prefix", inner() }`). The runtime stores at most 16
results from that call, after up to 49 fixed positional fields in the same
batch, using the constructor's one-based list start. A parenthesized final
call (`{ "prefix", (inner()) }`) uses the fixed one-result path. Nil holes,
trailing nils, and keyed fields evaluated before the final list suffix retain
their Lua 5.4 behavior. If the final call returns more than 16 values, that
call has already run, then the constructor errors before applying the list
suffix. Vararg functions with fixed parameters before `...` may use their open
varargs as the final positional table-list suffix (`function(head, ...) return
{ "prefix", head, ... } end`). The runtime starts the vararg window after the
fixed parameters, preserves actual counts and nil holes, and accepts at most
16 varargs and 49 fixed positional fields in that batch. Zero varargs leave
the fixed prefix intact. Parenthesized varargs use Lua's single-result
adjustment. Similarly, `return head, ...` forwards the fixed return prefix and
only the arguments after the fixed parameters; `return outer(head, ...)`
passes the fixed prefix and bounded varargs to the returned closure. A returned
call may receive at most 16 arguments total. Oversize forwarded calls fail
before invoking the outer closure. A non-tail call can also use `...` as its
final argument suffix when its result count is fixed between zero and eight,
including calls used by local or existing-variable multiple assignment and
calls whose results are discarded. Fixed arguments before `...` and actual
varargs after the function's fixed parameters are combined in order; nil holes
and zero varargs are retained. This call window is capped at 16 and its
fixed-parameter offset at 1023. An oversized call errors before invoking its
callee, after earlier expression evaluation has already occurred as in Lua.
The final open argument of a fixed-result non-tail call may itself be a call
whose final argument forwards the current function's `...`, for example
`local n = outer("prefix", inner("fixed", ...))`. The inner call's actual
results are appended after the outer fixed prefix; the inner argument window
and combined outer argument window are each capped at 16, and the outer result
count is fixed at at most eight. If the inner result count would exceed the
remaining outer argument window, the inner call has run but the outer call is
not invoked. This composition is a bounded runtime operation, not general
dynamic-top support.
There is no dynamic result top: variable-result non-tail calls, open varargs in
other expression positions, and general `TAILCALL` remain unsupported. Calls resolve through
the explicit environment supplied to `load`;
an absent key does not fall through to the host globals. Call targets must be
LuaNC or C function closures; callable objects and their `__call` handlers
are not invoked. The loaded source is not emitted as native code and does not
use the dynamic chunk cache. The prebuilt fast frontend module is still native
code loaded by the Native Dynamic host; this experiment does not claim that
loading the frontend itself is interpreter-free.

This is not full Lua compatibility or a sandbox. It does not implement
closures deeper than eight levels, open vararg calls outside the bounded
returned-call and fixed-result non-tail call suffixes (including the bounded
open-vararg/open-result composition above), open results outside
final returns, final argument suffixes and final positional table-list suffixes, general tail calls,
callable-object behavior, coroutine behavior, capability allowlists, or
resource isolation. An unsupported or malformed program fails
at `load` before the loaded chunk can perform effects. Normal Native mode
continues to use the native compiler path.

## Experimental interpreter-first JIT slice

The direct x86-64/AArch64 backends emit `LNCJIT1`; the C runtime reuses
`lnc_jit_install` / `lnc_jit_open_prog` for executable mapping and closure
ownership. `LNC_LOAD_JIT` first follows the embedded fast frontend's LNCIR1
loader. For a structurally restricted subset (numeric/boolean/nil constants,
register moves, bounded fixed-count copies of incoming varargs,
arithmetic/comparison, validated numeric `FORPREP`/`FORLOOP` pairs, branches,
and exactly one fixed result), the
returned closure interprets its first three calls. On the third completed
call it asks the in-process fast frontend for an architecture-matched
`LNCJIT1`, validates/installs it into that state, and retains the opened
closure through a GC-managed upvalue. Later calls dispatch to the native
entry. The loaded chunk is never passed to the external C compiler and no
chunk `.so` is written. A frontend or executable-mapping failure leaves the
closure in the IR tier; unsupported effectful IR uses the ordinary interpreter
closure from the start. Unused string entries may remain in the serialized
constant pool; any instruction that loads a string keeps the chunk interpreted.
`LUANC_JIT_DEBUG=1` reports those choices for tests.

The arithmetic opcodes call the same checked runtime helpers in IR and native
tiers. Those helpers perform Lua numeric-string conversion and can invoke a
runtime arithmetic metamethod, so a structurally eligible chunk is not
guaranteed effect-free for arbitrary arguments. Differential tests cover
integer wrap, mixed numbers, numeric strings, division/modulo edges, and table
`__add` success/error callbacks; each callback ran once with matching results
in interpreter and promoted tiers. This does not establish every arithmetic
metamethod or userdata case.

The same state may load a pure numeric helper and an effectful event script
under `LNC_LOAD_JIT`. For example, the helper source
`local speed, mass = ...; return speed * speed + mass * 3` is eligible because
its only input operation copies a fixed number of incoming values and its
remaining operations are arithmetic plus one return. A second loaded chunk
may read `event.speed` and `event.mass`, call that helper, and update a state
table; its environment/table/call operations keep the outer chunk in the IR
interpreter. After three successful calls the helper alone installs its
native target. `LNC_LOAD_INTERPRETER` runs both chunks through IR. The loading
policy belongs to the state; this is per-chunk eligibility, not a per-function
policy switch. The explicit environment is shared by the chunks as supplied
by the host and is not a security sandbox.

An embedding can select this mode before calling Lua's `load`:

```c
if (!lnc_set_load_policy(S, LNC_LOAD_JIT)) {
  /* This build does not provide the requested runtime mode. */
}
```

Then load both dynamic chunks with the same explicit environment:

```lua
local physics = assert(load("local speed,mass=...; return speed*speed+mass*3",
  "=physics", "t", env))
env.physics = physics
local step = assert(load(event_script_source, "=event-script", "t", env))
```

The helper can promote while `step` remains interpreted. Use
`LNC_LOAD_INTERPRETER` to run both chunks in IR instead. Native Dynamic remains
the default for new states, and Disabled rejects dynamic loads.

This slice is deliberately narrow: calls, environment access, table/string
operations, nested functions, multi-result returns, binary chunks, and other
effects are not promoted. They retain the experimental interpreter behavior
when the LNCIR loader accepts them. Builds without the direct Linux backend
reject `LNC_LOAD_JIT`; there is no native C-toolchain fallback. This is not
LuaJIT parity, and no speedup is claimed. Native default, explicit interpreter
mode, and strict AOT remain separate. The explicit environment supplied to
`load` is captured by both tiers, but it is not a security sandbox.

Nested closure promotion is specifically unsupported even for a no-capture
arithmetic child. The LNCIR1 runtime creates that child with its validated
serialized code and capture cells, while the current LNCJIT1 install path
opens only a module entry compiled from source. It has no checked mapping from
an LNCIR1 child descriptor to a native module function-table entry and its
capture ABI. Supplying a synthetic source name would not provide the child's
program and cannot safely promote it. The generated-host gate checks that
escaped nested arithmetic closures match PUC Lua, remain C-backed IR closures
under both policies, and survive a full collection; the existing capture test
checks shared mutation and collection. A future native-closure slice needs a
validated child-function identity/entry and an explicit mapping from each
capture descriptor to GC-owned upvalue cells before promotion can be claimed.

The focused generated-host gate also runs three samples per policy using the
same host, source, `os.clock()` measurements, and 100,000-call warm loop. It
records load time, calls one through three (call three includes promotion in
JIT mode), and warmed calls per second. Those are reproducibility measurements,
not a claim that the JIT is faster.

Capability control is a separate policy axis. A future allowlist should be
constructed explicitly per state and should govern which host APIs/functions
are reachable from loaded code. It must cover C functions and library tables,
not only globals named by the source. Resource limits and strong isolation
need their own tested mechanism; neither a restricted environment nor this
loader switch provides them.

## C API GC roots

The precise collector does not scan values held only in C local variables.
When a value returned by an allocating API must survive another allocating
call, keep it reachable from a live runtime frame or protect it with
`lnc_pushroot` and later balance that root with `lnc_poproot`. This applies to
new strings, tables, closures, and other GC-managed values. Passing a freshly
allocated key or closure directly as an argument to another allocating API
does not root the temporary across that call.

The public state layout changed for the policy field, so dynamic module ABI is
incremented. Rebuild native dynamic modules and fast compiler caches against
the new runtime before loading them.
