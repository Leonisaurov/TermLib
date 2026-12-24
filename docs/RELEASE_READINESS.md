# Release readiness criteria

This document is the explicit gate for the integrated candidate on
`integration/g10-luanc`. It separates the **conventional product** (TermLib,
LuaMake, Studio, reference applications, transactional installers,
reproducible conventional distribution, performance budgets) from the
**experimental capabilities** (LuaNC compiler/runtime, LÖVE Native, LÖVE
Android). It is a checklist, not an announcement: nothing here authorizes a
merge to `main`, a tag, a release or publication.

Historical evidence is preserved in
[RELEASE_READINESS_G14.md](RELEASE_READINESS_G14.md) and
[INTEGRATION_LEDGER.md](INTEGRATION_LEDGER.md). Q9 remains historical at
product `2c4f2f8` (DYNABI 4); Q11 focused validation remains at `eb797c0`
(Linux x86-64); Q12 and the Security Lab remain focused on standalone LuaNC
`007d5f4`. Those verdicts are never rewritten by a later candidate.

## Current integrated candidate

| Field | Value |
| --- | --- |
| Integration branch | `integration/g10-luanc` |
| Product Engineering candidate | `feat/product-engineering` head `2c3eefa715ea3c94a8b4783632272d23ca75d9d3`, code `7a86ef07dce29c1b3d2cb1b6d3a92059273292b4` |
| Integration merge | `0653e0166f60a2e0653483137c042b5bd3c8baeb` (integrates `2c3eefa`; integration base `79b4cc0f843703625baf041d4576785b3799e7db`) |
| Integration-only packaging fix | `3e18505f14dca1268539ac8b974103df0bfa9984` (excludes generated `compile_commands.json` from archives; archive stability CI assertion) |
| Compiler subtree / ABI | unchanged from `eb797c0`: DYNABI 6 (`luanc-dynamic-6`), runtime signature `e15efcb726b4e995`, header `ce4f032c1d64eb6c`; compiler subtree diff vs `79b4cc0` is empty |
| Exact CI runs and distribution hashes | `PRODUCT_PROVENANCE.md` at the repository root (excluded from archives) |
| Current independent product validation | **Q13 requested / in progress**; historical Q9/Q11 verdicts preserved; Q13 is not yet an acceptance |
| Release operations | none: no `main` merge, no tag, no release/publication |

## 1. Conventional product release-readiness criteria

The conventional product is release-ready only when **all** of these hold at
the exact candidate commit/tree. A green CI run is candidate evidence, never
independent acceptance.

1. **Traceable, clean candidate.** The exact commit/tree is recorded in the
   ledger and `PRODUCT_PROVENANCE.md`; working tree is clean; the integrated
   compiler subtree matches the recorded ABI (for the current candidate,
   DYNABI 6, runtime `e15efcb726b4e995`, header `ce4f032c1d64eb6c`); no
   unrelated branch or another front's worktree was modified.
2. **Mandatory integration CI is green at the exact head.**
   - `G10 integration` succeeds 4/4: native LuaMake contract (four
     modalities 22/22, launcher probe with `env -u LUA`/masked interpreters
     and explicit `LUA` override), distribution (reproducible archives,
     archive suite run, verified install/uninstall, `dist_product.py`,
     `reference_apps.py`, `native_install_check.py`, 45 product budgets,
     and archives unchanged after product checks), native distribution
     restore/relocate/use/uninstall, Studio E2E repeat.
   - `matrix` succeeds all jobs: Lua 5.1, 5.2, 5.3, 5.4, 5.5, LuaJIT, real
     terminals, ARM64 glibc, ARM64 Bionic/Termux, Studio E2E.
   - Any cancelled/failed run is identified by cause; a queued or superseded
     run is not evidence.
3. **Independent product acceptance on the integrated tree.** A Quality Lab
   report evaluates the exact candidate (currently Q13, see
   [Q13_PRODUCT_VALIDATION_REQUEST.md](Q13_PRODUCT_VALIDATION_REQUEST.md)):
   no open High/Medium finding on a conventional product surface; every
   residual condition is explicitly documented with a regression test or
   accepted limitation (for example the historical Q9 QA-021 limitation,
   corrected in Q11 with re-executed evidence). Historical Q9/Q11/Q12
   reports, pins and verdicts remain unchanged; Q13 must record the candidate
   it evaluated and must not claim certification from functional tests.
4. **Reproducible distribution provenance.** From a clean checkout,
   `lua tools/dist.lua package` produces byte-identical TermLib and LuaMake
   archives across repeated runs and caller umasks `0022`/`0002`, after
   `tests/reference_apps.py` and after product checks; sorted members,
   zero owner/mtime, normalized modes, verified `MANIFEST.sha256`, no
   `build/`, `.luamake/`, `.xmake/`, `__pycache__`, bytecode or generated
   `compile_commands.json`. Example manifests and direct source installation
   use only the documented installer; Lua and native C installers pass
   transactional upgrade/rollback/recovery/concurrency tests. Exact hashes,
   sizes and member counts are recorded in `PRODUCT_PROVENANCE.md`; at a
   release tag they are regenerated from the tagged tree.
5. **Conventional product functionality and budgets.** The full Lua suite
   passes (781 passed, 0 failed, 0 skipped at this candidate), compiler
   suites are unchanged (100 + 2 multistate), Studio PTY flows and process
   lifecycle pass, reference applications build/run/test/package/relocate,
   and all 45 product budgets pass with the documented CI headroom. Budgets
   are regression guards, not acceptance.
6. **Product documentation and scope separation.** README, quickstart,
   distribution, testing, security boundaries, product budgets, pending and
   CHANGELOG are reconciled with the candidate; QA-021 remains documented
   with its regression test; the six-track separation is stated (TermLib
   conventional, LuaMake conventional, TermLib Native, LuaNC, Interop SDK,
   LÖVE Native); experimental LuaNC/LÖVE Native/Android are never advertised
   as supported or included in the conventional release claim.
7. **Release operations require explicit owner authorization.** Only then:
   merge to `main`, create a version tag, publish artifacts/releases, and
   regenerate/publish the final archives from that exact tagged tree. No
   release, tag or publication has been performed here.

### Current status against these criteria

| Criterion | Status at this integration |
| --- | --- |
| Traceable integrated candidate | satisfied for merge `0653e01` + fix `3e18505`; docs tree pinned in `PRODUCT_PROVENANCE.md` |
| Mandatory CI at integrated head | product branch `2c3eefa` was green in runs `51666706397` (matrix) and `51666712992` (G10 integration); integrated head CI is recorded in `PRODUCT_PROVENANCE.md` once pushed |
| Independent product acceptance (Q13) | **pending** — Q13 request updated with integrated candidate; Quality Lab's existing pins still named `133a110` and must be repinned; Q13 is not acceptance |
| Reproducible distribution | **satisfied after fix `3e18505`** (clean-tree packaging excludes generated `compile_commands.json`; local `dist_product.py` passed; CI stability assertion added); exact final hashes in `PRODUCT_PROVENANCE.md` |
| Product functionality/budgets | product candidate CI green and local evidence recorded in `docs/HANDOFF_PRODUCT_ENGINEERING.md`; integrated head CI pending |
| Docs and scope separation | reconciled in this integration round (ledger/release readiness/Q13/distribution/budgets/testing/pending/CHANGELOG) |
| Owner authorization | **not granted**; remain blocked from merge/tag/publication |
| Overall conventional release verdict | **NOT READY** pending Q13 independent validation on the integrated tree, green integrated CI, and owner authorization |

## 2. Experimental capability gates (never part of the conventional release)

### LuaNC compiler (Strict AOT and Native Dynamic)

Status: **experimental; Strict AOT and Native Dynamic remain REJECTED.**
Q9 rejected both at DYNABI 4; Q11 focused gates passed at `eb797c0` while
known gaps remain; Q12/Security Lab at standalone `007d5f4` confirmed
**SEC-007 (High)** and **SEC-008 (Medium)** plus QA-003/035/036 and
`errors:46`/`gc:122`; the G14 continuation candidate (`b9ef892`,
`f75dd7a`, `c50acb9`) is not integrated and has no independent acceptance.
Q13 Security Lab is evaluating `b9ef892` separately.

Promotion out of rejected/experimental requires all of:

1. A completed owner handoff naming the exact implementation commit, ABI/DYNABI,
   runtime/header signatures and cache format; clean own `luanc` and `matrix`
   CI green at that exact commit (including ASan+UBSan, differential
   gcc/clang, cross aarch64/Bionic, distribution, PTY apps, macOS where
   applicable).
2. Independent Quality Lab/Security Lab acceptance at a new pin:
   SEC-007 and SEC-008 closed with executed sanitizer/triage evidence;
   SEC-001–003/SEC-006 residual trust/hardening items resolved or explicitly
   accepted; QA-003/035/036 independently re-verified or closed; known
   conformance gaps (`errors:46`, `gc:122`, L-026/L-038/L-011/L-023) resolved
   or explicitly accepted by the gate; no NEW official/corpus findings in
   both strict and dynamic modes.
3. Integration requirements in `docs/INTEGRATION_LEDGER.md`: integration
   patches minimal, compiler subtree merged and rebuilt from source, four
   contract modalities 22/22, launcher probe, native distribution
   install/upgrade/rollback/relocate/use/uninstall, six native apps in PTY,
   Studio E2E, dynamic cache/ABI tests, and a separate integrated candidate
   pin for the independent verdict. Strict AOT and Native Dynamic each need
   their own approving verdict before leaving REJECT; a focused pass or green
   CI is not approval.
4. Until then, no compiler candidate is merged into the integration branch,
   shipped in the conventional release or advertised as supported.

### LÖVE Native (desktop, opt-in)

Status: **experimental/opt-in.** Q9 was `RECHAZAR como experimental` at
`2c4f2f8` (historical); Q11 independently passed the Linux x86-64 scope at
`eb797c0` (L1/L2/L3/video/joystick/portable package; run `51597911609`), and
Interop I5 owner CI is green. It is not promoted to stable without a new
independent full-scope acceptance covering remaining platform/harness limits
and no open High/Medium finding; it remains an opt-in extension with its own
packaging/provenance (`love-native.json`).

### LÖVE Android (separate branch candidate, not integrated)

Candidate: `feat/love-android-native` docs head `2107035`, code commit
`aa51255` (handoff `docs/ANDROID_NATIVE.md` on that branch). Owner CI
`love-android` run `51664101263` and `matrix` run `51664101285` are green at
`aa51255`; the docs-only `2107035` matrix run was cancelled by concurrency
(no product failure inferred). It is **not** in this integrated tree and is
not independently validated.

Entry requires all of:

1. Completed owner handoff (present at `2107035`, with exact APK hashes,
   physical-device procedure and limits) and a green CI checkpoint at the
   exact code commit.
2. Independent Quality Lab validation (separate pin/report) of the Android
   track, including native audit and emulator evidence; Q9/Q11/Q12 preserved.
3. Physical ARM64 device execution evidence (the handoff explicitly states
   this has not been performed; API 34 x86_64 emulator only), ARM64 emulator
   coverage or equivalent, and a coroutine-plus-JNI-backed LÖVE API probe.
4. Controlled release keystore/signing policy if any distributable APK is
   proposed (current builds are debug-signed and not byte-reproducible).
5. Integration decision and cross-branch merge review by the integration
   owner; no APK/release/tag/publication before owner authorization. Until
   then it remains an unintegrated experimental candidate and never part of
   the conventional release claim.

### Android NativeActivity AOT prototype

Historical `docs/ANDROID_PROTOTYPE.md`: local Android 14 x86_64 emulator
execution only; not LÖVE Android, not physical-device coverage and not part
of any release claim. Superseded as a portability candidate by the
`feat/love-android-native` handoff above, but its historical evidence stays
preserved.

## 3. Gates between this integration and a conventional release candidate

1. Quality Lab repins Q13 to the integrated tree (`0653e01` + `3e18505` and
   docs head), executes Q13 independently and records a separate report;
   existing Q13 runs on `133a110` are pre-stabilization evidence only.
2. Integration CI is green at the exact pushed integration head (G10
   integration, matrix; plus required workflow runs) and recorded in
   `PRODUCT_PROVENANCE.md`.
3. Distribution archives are regenerated from the clean final tree; hashes,
   sizes and member counts are recorded in `PRODUCT_PROVENANCE.md` and
   `tests/dist_product.py` + budgets pass in CI.
4. Any Q13 finding on a conventional surface is fixed and revalidated without
   weakening gates; experimental components remain outside the claim.
5. Explicit owner authorization for merge to `main`, version tag, release and
   publication. None has been performed by this integration round.
