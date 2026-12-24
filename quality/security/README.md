# Independent Security Lab

This directory is the defensive security arm of the Quality Lab. It is
separate from semantic conformance, performance and functional acceptance:
a green security job does not replace a conformance verdict, and a conforming
compiler is not automatically secure.

## Documents

- `THREAT_MODEL.md` — architecture, trust boundaries, trusted/untrusted input,
  executable artifacts and security assumptions.
- `JIT_REVIEW.md` — independent review of the `007d5f4` direct x86-64 backend,
  LNCJIT1 mapping/lifecycle, cache permissions and executable-memory policy.
- `BINARY_CACHE_REVIEW.md` — LNCJIT1, LNCBIN1 and PUC 5.4 binary chunk parsing,
  executable cache ownership, atomic publication and trust assumptions.
- `ECOSYSTEM_INTEROP_REVIEW.md` — Interop SDK, LuaMake, Studio, TermLib, LÖVE
  Native, distribution, dependency provenance and CI review.
- `../reports/SECURITY_FINDINGS.md` — separate security findings register
  (`SEC-xxx`).
- `../reports/SECURITY_ASSESSMENT_007d5f4.md` — revision-specific security
  recommendation (Strict AOT and Native Dynamic evaluated separately).

## Executable infrastructure

| Script | Purpose |
| --- | --- |
| `quality/security/jit_audit.lua` | W^X mapping lifecycle, no-RWX `/proc/self/maps`, cache permissions/symlink refusal, insecure fastlib-directory refusal, corrupt cache rebuild, strict artifact independence |
| `quality/compiler/direct_backend.lua` | Independent direct-vs-fallback semantic/native verification, strace no-child-exec, LNCJIT1 blobs, executable mapping lifecycle, separate-unit link/run (two-state API is integration-only at this pin) |
| `quality/security/fuzz_binary.lua` | Deterministic bounded fuzzing of Lua source parsing/IR/x64 emission, PUC binary chunks, LNCBIN1 snapshots, cache metadata mutations; preserves failing case |
| `quality/security/resource_probe.lua` | Bounded cache/file-descriptor/mapping growth, retained-closure mappings, catchable stack exhaustion, cleanup effectiveness |
| `quality/security/sanitizer_triage.lua` | Separates sanitized direct JIT, sanitized C fallback (`LUANC_JIT=0`) and an unsanitized control on the same runner; preserves exact stdout/stderr |
| `quality/security/ecosystem_audit.sh` | Static Interop/runtime contract markers, CI permissions/action pinning and ecosystem trust-boundary evidence |
| `quality/security/audit.lua` | Existing product/dynamic security probes (data-as-code, cache/privacy, CLI secret non-echo) |
| `quality/native/audit.lua` | Strict vs Native Dynamic artifact/dependency/symbol audit |

The workflow profile is `workflow_dispatch profile=security` (pin:
`quality/pins/security.pin`). It has:
- `Security Lab audit`: ABI, JIT audit, direct-backend verification, fuzz,
  resource probe, product security audit, native audit and ecosystem static
  evidence.
- `Security Lab sanitizers`: ASan+UBSan bounded fuzz and dynamic/cache tests,
  plus the JIT memory-policy audit under sanitizers.

## Scope discipline

- Pins are exact commits; branch names are never proof.
- Historical Q9/Q11 evidence and pins are not modified.
- No implementation on another agent's branch is edited.
- No exploit payloads or external-system testing are produced.
- Resource-exhaustion measurements are not execution isolation.
- Findings distinguish confirmed defects from hardening opportunities,
  architectural limitations and remediation verification.
