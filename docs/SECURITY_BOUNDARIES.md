# Product security boundaries

This document maps the security-sensitive boundaries of the conventional
TermLib / LuaMake / Studio product and hands them to the dedicated security
review front. It is a **boundary inventory and handoff**, not a security
certification. Functional and integration tests are regression evidence only;
they never establish that the product is secure against an adversary.

Related existing material: [G10 security audit](G10_SECURITY_AUDIT.md)
(data/scripts/caches/native modules), `quality/security/audit.lua` and the
Quality Lab `feat/quality-lab` security/Q12 harness, plus
[stability.md](stability.md) and [process.md](process.md).

## Trust model (what is and is not a sandbox)

- **`xmake.lua`, project modules and package recipes are executable Lua by
  design.** They run in the project's environment as the invoking user and can
  use the standard library/OS helpers. LuaMake is a build tool, not a
  sandbox for untrusted project code. Serialized data (cache, lockfile,
  repository index, settings/drafts) is loaded as data in an empty
  environment; that boundary is tested (`tests/test_evaluator.lua`,
  `tests/test_studio.lua`).
- **A distribution prefix belongs to the user who installs it.** Install,
  upgrade and uninstall operate only on paths recorded in the installation
  manifest and within the given prefix. User files in the prefix are not in
  the manifest and must never be removed.
- **Nothing in this round changes the compiler, Android, Quality Lab or LÖVE
  Android branches**, the DYNABI 6 runtime/header identity, or the Q9/Q11
  evidence. LuaNC/LÖVE Native remain experimental and opt-in; no security
  claim is extended to them here.

## Sensitive product surfaces

| Surface | Boundary / control | Evidence in this round | Status |
| --- | --- | --- | --- |
| Distribution archives (`tools/dist.lua package`) | Only the project's own source files; nested `build/`, `.luamake/`, `.xmake/`, `__pycache__`, generated `compile_commands.json`, `.pyc/.pyo` excluded; sorted members, zero owner/mtime, normalized modes independent of umask | `tests/dist_product.py` checks members, metadata, umask reproducibility, exclusions and size budgets; `3e18505` adds the reference-test `compile_commands.json` probe and CI archive-stability check | enforced by test |
| Source install/upgrade/uninstall (`tools/dist.lua` + `tools/dist_install.lua`) | Manifest entries validated as normalized relative paths (no absolute path, `..`/`.` component, backslash, NUL). Transactional POSIX-rename install/upgrade/uninstall with stage/rollback journal, crash recovery (`moving_old`, `placing_new`, `committed`, `uninstall_moving`, `uninstall_committed`), unmanaged-file preservation, prefix lock serialization and package lock. Uninstall validates the complete manifest before moving/deleting anything | `tests/test_dist_install.lua` (10 recovery/rollback/failure tests), `tests/dist_product.py` (upgrade/orphan/user-file/unsafe-manifest/tamper/concurrent install+package/recover), `tests/soak_luamake.lua` cleanup scenarios | enforced by tests; hand off for adversarial review |
| Native distribution installer (`tools/native_install.c`) | Same manifest path confinement in C, journaled crash recovery with `recover PREFIX`, transactional uninstall, prefix lock with stale-owner reclaim (dead pid); unsafe manifest aborts before moving/unlinking files | `tests/native_install_check.py` (24 checks: install/upgrade/failed-upgrade rollback/unsafe manifest/journal states/concurrent installs/uninstall), `tools/dist_native_check.sh` (artifact lifecycle), g10 CI | enforced by tests; C changes still need dedicated adversarial review + native CI rerun |
| Archive verification (`tools/dist.lua verify`) | Rejects malformed/unsafe/duplicate manifest entries; reads only inside the verified tree; hashes every listed file | `tests/dist_product.py` tampered manifest check; `dist_native_check.sh` | enforced by test |
| Package manager (`luamake/package.lua`, `pkgtool.lua`, `pkgdef.lua`) | Downloaded archives require SHA-256 before extraction; unsafe tar member types/paths rejected; git URLs rejected; package recipes are executed by design; credentials/secrets not printed | `tests/test_package.lua`, `tests/test_remote_cache.lua`, `tests/test_pkgtool.lua` (pre-existing) | preserve; no new package changes |
| Object cache / remote cache | Content-addressed identity, integrity check, atomic publish, HMAC-authenticated metadata, bounded downloads; local cache directory permissions remain a documented partial | `tests/test_objcache.lua`, `tests/test_remote_cache.lua` | partial (documented in G10 audit; unchanged) |
| Process jobs (`shared/process.lua`) | Shell-quoted commands; private temp directory from `mktemp -d` (0700) shared per process with unique job file prefixes; cleanup uses `os.remove` and removes the shared directory when the last job cleans up; output bounded by `max_output_bytes`; cancellation signals the job's process group only when it is the leader and verifies pid/start-time identity via `/proc` | `tests/test_process.lua` (including shared temp cleanup, partial status, group cancellation) | partial: descendants that leave the process group are outside the cancellation guarantee; no signal handlers in pure Lua |
| Studio process execution / cancellation | Studio spawns only `luamake`, `git` (read-only operations) and `find` (global search), with shell quoting; one `terminate_job` helper sends TERM+KILL, bounded-waits and cleans temporary files for build/run/git/search jobs on cancel/quit | `tests/studio_e2e.py`, `tests/studio_love_e2e.py`, `tests/studio_process_e2e.py` (OSC 52 copy, palette test, quit during active target, no orphan process); matrix + g10 CI | enforced by tests |
| Studio settings/drafts/workspace | Serialized Lua data in empty environment; fields validated/dropped; explicit recovery never silently writes to disk | `tests/test_studio.lua` | enforced by test (pre-existing) |
| Terminal rendering of untrusted text | Log/list/table/virtual-list/editor content is sanitized so C0/DEL controls become visible markers; untrusted strings never emit raw escape sequences through styled spans | `tests/test_components.lua`, `tests/test_logviewer_app.lua`, `tests/test_dbexplorer_app.lua`, `tests/test_accessibility.lua`; Unicode sanitize fast path covered by `tests/test_unicode.lua` | enforced by test; review Unicode/control edge cases |
| Clipboard / OSC 52 (`termlib.caps`, `App:copy`, Studio `copy`) | Deny by default; only sends OSC 52 when the user sets `TERMLIB_OSC52=allow`; Studio `copy` is explicit (`Alt-C`/palette) and reports denial; paste is terminal bracketed paste handled by widgets | `tests/test_caps.lua` (policy + OSC 52 bytes), `tests/studio_process_e2e.py` (PTY OSC 52 sequence + report) | enforced by tests |
| OSC 8 hyperlinks, kitty keyboard, focus events | Capability-gated in `termlib.caps`; application decides whether to emit links; no clipboard readback API | `tests/test_caps.lua` | preserve |
| Input parser (`src/termlib/input.lua`) | Parses untrusted terminal bytes; linear cursor, bounded paste handling, split-sequence retention; no command execution | `tests/test_input.lua` (including large plain chunk and split paste marker) | hand off for fuzzing/bounds review |
| LuaMake toolchain discovery (`luamake/toolchain.lua`) | `which()` scans PATH in Lua; a non-executable file in PATH is returned like `command -v` and fails at exec; toolchain identity uses compiler path/size/mtime/version and dynamic wrapper re-probing; cached probes live in project `.luamake` | `tests/test_native.lua` (compiler identity, CPATH env invalidation, no-op untouched) | hand off: PATH scan semantics and probe-cache trust need adversarial review |
| Package extraction and native LuaNC runtime | LuaNC dynamic cache refuses group/world-writable directories; dynamic modules validated by content hash; strict AOT lacks `package.path` (L-007); dynamic runtime invokes the host C compiler by design | `compiler/tests/run_dynamic_cache_tests.lua`, Q11 focused evidence | experimental/opt-in; out of conventional certification scope |
| CI workflow permissions (SEC-005) | Product `.github/workflows/matrix.yml` now declares top-level `permissions: contents: read` (g10/corpus/quality already did); actions still use tag refs and compiler/interop workflows remain to be coordinated with their owners | `.github/workflows/*.yml`; Q12/Security Lab `SECURITY_FINDINGS.md` SEC-005 | partial: action SHA pinning + compiler/interop workflow permissions need independent/owner remediation |
| Terminal ports / platform | POSIX shell, `stty`, `find`, GNU-compatible `tar --sort/--mtime/--owner/--group/--numeric-owner/--mode` for reproducible source archives, `setsid`, `sleep` are required where used; Windows is not supported by LuaMake; Android/Termux uses `/system/bin/sh` fallback for generated launchers | `docs/process.md`, `docs/dependencies.md`, matrix CI | documented limitation |

## Quality Lab Q12 / Security Lab status preserved

- Q12 focused validation (`feat/quality-lab` `f5c2402` / run `51653597309`)
  and Security Lab run `51651530036` (lab `71bae5e`) evaluate the standalone
  LuaNC direct-JIT candidate `007d5f4`, not this integrated product tree.
  **SEC-007 (High, sanitized direct-JIT crash)** and **SEC-008 (Medium,
  `lnc_jit_closestate` close-path UAF)** remain **CONFIRMED open** and
  release-blocking for Native Dynamic until the compiler owner fixes them and
  the dedicated Quality/Security front independently revalidates with a new
  pin. SEC-001/SEC-002/SEC-003/SEC-006 hardening/trust items remain open or
  documented. Strict AOT and Native Dynamic remain rejected; this product
  branch does not change compiler internals, DYNABI 6, or Q9/Q11/Q12 evidence.
- This product candidate (Product Engineering merge `0653e01` plus packaging
  fix `3e18505`) pins the integrated compiler subtree unchanged from
  `79b4cc0`/`eb797c0` (DYNABI 6, runtime `e15efcb726b4e995`, header
  `ce4f032c1d64eb6c`); no security claim is made for experimental
  LuaNC/LÖVE Native/Android execution. Product functional tests are
  regression evidence only.
- **Q13 campaign handoff**: the Quality Lab Q13 security pin still names
  `PRODUCT_REF=133a110` (pre-stabilization) and LuaNC remediation `b9ef892`;
  the integration owner updated
  [Q13_PRODUCT_VALIDATION_REQUEST.md](Q13_PRODUCT_VALIDATION_REQUEST.md) to
  require repinning the product revision to the integrated tree
  (`0653e01` + `3e18505`) before Q13 can accept the transactional installers.
  Q13 has not produced an independent verdict; SEC-007/SEC-008 remain
  CONFIRMED until that independent security evidence clears them.

## Round 3 stabilization hardening (review focus)

1. `tools/dist_install.lua` + `tools/dist.lua`: transactional/recoverable
   Lua installer and uninstaller, journal phases, staging/rollback dirs,
   unmanaged-file backup/restore, prefix/package locks, `recover` command.
   Adversarial review requested for journal tampering, symlink handling,
   path confinement during recovery, lock stale-reclaim races and
   interruption at every phase.
2. `tools/native_install.c`: journaled C recovery/uninstall/lock/recover,
   stale-owner reclaim, manifest path validation. Needs independent review
   and native CI rerun; `tests/native_install_check.py` is local regression
   evidence, not a security proof.
3. `studio/app.lua`: unified `terminate_job` cancellation/cleanup for
   build/run/git/search jobs; OSC 52 copy policy; PTY tests cover active-run
   quit cleanup and clipboard policy opt-in.
4. `src/termlib/input.lua` / `unicode.lua`, `luamake/toolchain.lua`: fuzz
   malformed UTF-8, huge pastes, control bytes, PATH scan and probe-cache
   trust.
5. CI matrix workflow permissions tightened to `contents: read`; action SHA
   pinning and compiler/interop workflow permissions remain for owners
   (SEC-005 partial).

## Handoff to the dedicated security review front

Owner/front: Quality Lab security profile (`feat/quality-lab`,
`quality/security/audit.lua`, reports under `quality/reports/`), coordinated
through the integration/Quality Lab handoff process. Preserve Q9 historical
verdicts and Q11 focused Linux x86-64 evidence; do not rewrite them.

Requested review scope (not a certification request; full request in
[Q13_PRODUCT_VALIDATION_REQUEST.md](Q13_PRODUCT_VALIDATION_REQUEST.md)):

- Adversarial tests for manifest path traversal/duplicates/symlinks/journal
  tampering in `tools/dist.lua`, `tools/dist_install.lua` and
  `tools/native_install.c` across install, upgrade, recovery, rollback,
  uninstall, verify and concurrent operations.
- Re-run `tests/dist_product.py`, `tests/native_install_check.py`,
  `tools/dist_native_check.sh` (CI/native), `python3 tests/reference_apps.py`,
  `python3 tools/check_product_budgets.py`, `tests/studio_process_e2e.py`
  and the Studio/PTY suites on the integrated candidate.
- Review the process-engine temp directory/cleanup changes, installer locks
  and Studio clipboard/cancellation policy; confirm no default-policy
  clipboard write, no orphan processes and no cross-prefix deletes.
- Review toolchain PATH scan/probe cache and input parser fuzz bounds;
  preserve Q9/Q11 historical and Q12/SEC-007/SEC-008 status.
- Record findings separately; functional tests in this branch must not be
  presented as security certification.

No security certification, penetration-test result, or full-ecosystem
acceptance is claimed by this document or by the product tests.
