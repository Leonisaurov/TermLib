# Runtime loading policy (first slice)

LuaNC keeps compile-time execution mode separate from the policy applied by
each `lnc_state` at run time. A strict AOT executable remains strict AOT and
does not gain a loader because this API exists. A Native Dynamic state defaults
to the existing native loader, preserving current behavior.

The C API `lnc_set_load_policy` accepts `LNC_LOAD_NATIVE` and
`LNC_LOAD_DISABLED`. The policy is stored per state, so changing one state does
not change another. `LNC_LOAD_INTERPRETER` is reserved and rejected: this
runtime has no interpreter backend. It must never fall through to native
compilation. Disabled policy is checked at the common `lnc_load_dynamic`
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

An interpreter policy can be enabled only when an actual in-process evaluator
exists. That evaluator should consume verified LuaNC IR (or a separately
validated PUC bytecode representation), execute supported operations in the
same state, preserve `_ENV`, closures, errors, and coroutine behavior, and
reject unsupported operations explicitly. It must not invoke `LUANC_BIN`, a
host compiler, a subprocess, or silently fall back to native code.

Capability control is a separate policy axis. A future allowlist should be
constructed explicitly per state and should govern which host APIs/functions
are reachable from loaded code. It must cover C functions and library tables,
not only globals named by the source. Resource limits and strong isolation
need their own tested mechanism; neither a restricted environment nor this
loader switch provides them.

The public state layout changed for the policy field, so dynamic module ABI is
incremented. Rebuild native dynamic modules and fast compiler caches against
the new runtime before loading them.
