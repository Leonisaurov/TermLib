# Runtime loading policy (first slice)

LuaNC keeps compile-time execution mode separate from the policy applied by
each `lnc_state` at run time. A strict AOT executable remains strict AOT and
does not gain a loader because this API exists. A Native Dynamic state defaults
to the existing native loader, preserving current behavior.

The C API `lnc_set_load_policy` accepts `LNC_LOAD_NATIVE` and
`LNC_LOAD_DISABLED` in normal builds. The policy is stored per state, so
changing one state does not change another. `LNC_LOAD_INTERPRETER` is accepted
only by a supported dynamic build compiled with
`LUANC_EXPERIMENTAL_IR_INTERP=1`; a runtime process opts in with
`LUANC_LOAD_POLICY=interpreter`. Strict AOT builds do not receive the
interpreter dispatch even when the build environment variable is set.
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
verified single-function lowered IR to LNCIR1, validates the complete payload
before returning a GC-managed callable closure, and executes it in the same
state and environment. Constant/move, arithmetic/comparison, control-flow,
environment access, ordinary table construction/field/index operations, and
fixed-arity/fixed-result calls are supported. Variable-result calls,
TAILCALL, nested functions, unsupported operations, and binary chunks are
rejected. Calls resolve through the explicit environment supplied to `load`;
an absent key does not fall through to the host globals. Call targets must be
LuaNC or C function closures; callable objects and their `__call` handlers
are not invoked. The loaded source is not emitted as native code and does not
use the dynamic chunk cache. The prebuilt fast frontend module is still native
code loaded by the Native Dynamic host; this experiment does not claim that
loading the frontend itself is interpreter-free.

This is not full Lua compatibility or a sandbox. It does not implement nested
closures, variable-result/tail calls, callable-object behavior, coroutine behavior, capability
allowlists, or resource isolation. An unsupported or malformed program fails
at `load` before the loaded chunk can perform effects. Normal Native mode
continues to use the native compiler path.

## Separate JIT mode (not yet implemented)

The direct x86-64 and AArch64 JIT backends already emit `LNCJIT1` blobs, and
the C runtime has `lnc_jit_install` / `lnc_jit_open_prog` for mapping and
opening those programs in a state. This is separate from both the C-toolchain
Native Dynamic loader and the LNCIR interpreter. A future JIT load policy
needs a distinct fastlib operation that returns a validated architecture-
matching `LNCJIT1` blob, a per-state policy value, explicit architecture and
runtime-signature checks, and a GC-owned callable/module lifetime. It must
fail closed when the direct backend is unavailable; it must not route through
the native compiler or silently fall back to LNCIR. Validation needs cold and
warm generated-host runs, error/GC and multi-state checks, and honest target
coverage (including platform executable-memory limits). Until that slice is
implemented, the existing direct JIT tests do not mean `load()` has a JIT
mode.

Capability control is a separate policy axis. A future allowlist should be
constructed explicitly per state and should govern which host APIs/functions
are reachable from loaded code. It must cover C functions and library tables,
not only globals named by the source. Resource limits and strong isolation
need their own tested mechanism; neither a restricted environment nor this
loader switch provides them.

The public state layout changed for the policy field, so dynamic module ABI is
incremented. Rebuild native dynamic modules and fast compiler caches against
the new runtime before loading them.
