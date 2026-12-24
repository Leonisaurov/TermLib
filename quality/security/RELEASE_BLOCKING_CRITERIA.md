# Security Lab release-blocking criteria

The Security Lab is a permanent, independent gate. Passing it is **one**
input to a component-specific decision; it never substitutes for semantic
conformance, Strict AOT, Native Dynamic, performance or ecosystem verdicts,
and a green functional test is never security evidence.

## Blocking conditions (must be zero for the stated execution model)

A component/revision is **security-BLOCKED / NOT SECURITY-ACCEPTED** when any
of the following is confirmed under independent execution at its pinned
commit:

1. **Memory-safety diagnostic** — ASan/UBSan (gcc or clang, `-O0`) reports a
   crash, invalid access, use-after-free, double-free, undefined behavior,
   sanitizer abort or timeout on the dynamic/cache/JIT-harness/fuzz/triage
   matrix. This includes a sanitizer-only defect such as `SEC-007`/`SEC-008`
   in Q12; an unsanitized pass never clears it.
2. **W^X or executable-memory violation** — generated code is mapped or
   granted `W+X`, executable mappings are not released when the owning
   closures die, or a non-private/symlinked cache directory is used. Missing
   AArch64 instruction-cache synchronization is also blocking for that port.
3. **Security acceptance claimed without sanitizer coverage** — a build/test
   path disables sanitizer instrumentation for the component under test
   without an explicit, documented scope limitation *and* independent
   coverage of the omitted path. Stripping flags for an internal tool build is
   a documented caveat until the affected component is re-tested sanitized;
   it is not silently accepted as sanitized evidence.
4. **Confirmed untrusted-input memory defect** — malformed source, binary
   chunk, snapshot, cache metadata or native blob reaches a memory-safety
   failure through a documented public API under the declared trust boundary.
5. **Blocking finding in the register** — any `SEC-xxx` marked High/Medium
   blocker for the component is still **CONFIRMED open**; a fix is not
   accepted until re-executed at the new pinned revision.
6. **Non-private executable cache / trust-boundary misstatement** — cache
   privacy checks regress, or documentation presents ABI/runtime signatures
   as authentication/isolation when they are compatibility checks only.

Low hardening items (for example `SEC-002`, `SEC-003` partial hardening) are
recorded separately and do not convert a sanitizer pass into a security
acceptance if a blocking condition above remains; project owners decide
whether they block release.

## Non-blocking / scope-limited items

- Resource/DoS limits (cache budgets, file counts, RSS, compile latency) are
  reported as resource evidence. A bounded default cache (`16 MiB` at Q13)
  closes the unbounded-disk half, but no per-chunk compile quota or sandbox
  exists; applications accepting semi-trusted scripts still need OS limits.
- No execution isolation (`SEC-004`): valid Lua/native code runs with process
  privileges. Reports must not describe the compiler/runtime or a native
  extension as a sandbox.
- Same-user cache/module substitution (`SEC-006`), CI action pinning and
  least-privilege defaults (`SEC-005`) remain hardening/process conditions
  with owner and revision recorded.

## Mandatory evidence per Security Lab acceptance

For a candidate revision pin:

- ABI/DYNABI/runtime/header identity and architecture scope;
- `q13_jit_audit.lua` (or successor) static + runtime policy audit;
- independent runtime/cache/lifecycle matrix and direct-backend verification;
- bounded fuzz and resource probe;
- product/ecosystem static/dynamic audit where the product changed;
- **both** clang and gcc ASan+UBSan diagnostics for dynamic/cache/fuzz/
  JIT-harness/triage when the change touches JIT/runtime code; preserve raw
  logs and never hide a diagnostic behind a baseline or sanitizer skip;
- exact pin, workflow run ID, lab commit and artifact paths recorded in the
  revision report.

## Verdict vocabulary

- **SECURITY-ACCEPTED (scope limited)**: no blocking condition for the stated
  scope at the pinned revision; scope limits stated (platform, trusted-code
  assumption, no sandbox).
- **BLOCKED**: one or more blocking conditions confirmed open.
- **NOT REVALIDATED**: no new executed evidence at this pin.
