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
| Distribution archives (`tools/dist.lua package`) | Only the project's own source files; nested `build/`, `.luamake/`, `.xmake/`, `__pycache__`, `.pyc/.pyo` excluded; sorted members, zero owner/mtime, normalized modes independent of umask | `tests/dist_product.py` checks members, metadata, umask reproducibility, exclusions and size budgets | enforced by test |
| Source install/upgrade/uninstall (`tools/dist.lua install/uninstall`) | Manifest entries are validated as normalized relative paths (no absolute path, `..`/`.` component, backslash, NUL). Upgrade removes only orphaned files recorded by the previous valid manifest and never touches unlisted user files; uninstall validates the whole manifest before deleting anything | `tests/dist_product.py` upgrade/orphan/user-file/unsafe-manifest/tamper checks | enforced by test; hand off for adversarial review |
| Native distribution installer (`tools/native_install.c`) | Same manifest path confinement in C for transactional install/upgrade/rollback/uninstall; unsafe manifest aborts before moving/unlinking files | `tools/dist_native_check.sh` covers upgrade/rollback/user files; new `valid_member` validation needs the dedicated review front's adversarial tests | partial: C changes need independent review + CI rerun |
| Archive verification (`tools/dist.lua verify`) | Rejects malformed/unsafe/duplicate manifest entries; reads only inside the verified tree; hashes every listed file | `tests/dist_product.py` tampered manifest check; `dist_native_check.sh` | enforced by test |
| Package manager (`luamake/package.lua`, `pkgtool.lua`, `pkgdef.lua`) | Downloaded archives require SHA-256 before extraction; unsafe tar member types/paths rejected; git URLs rejected; package recipes are executed by design; credentials/secrets not printed | `tests/test_package.lua`, `tests/test_remote_cache.lua`, `tests/test_pkgtool.lua` (pre-existing) | preserve; no new package changes |
| Object cache / remote cache | Content-addressed identity, integrity check, atomic publish, HMAC-authenticated metadata, bounded downloads; local cache directory permissions remain a documented partial | `tests/test_objcache.lua`, `tests/test_remote_cache.lua` | partial (documented in G10 audit; unchanged) |
| Process jobs (`shared/process.lua`) | Shell-quoted commands; private temp directory from `mktemp -d` (0700) shared per process with unique job file prefixes; cleanup uses `os.remove` and removes the shared directory when the last job cleans up; output bounded by `max_output_bytes`; cancellation signals the job's process group only when it is the leader and verifies pid/start-time identity via `/proc` | `tests/test_process.lua` (including shared temp cleanup, partial status, group cancellation) | partial: descendants that leave the process group are outside the cancellation guarantee; no signal handlers in pure Lua |
| Studio process execution / cancellation | Studio spawns only `luamake`, `git` (read-only operations) and `find` (global search), with shell quoting; active build/run/git jobs are killed and cleaned on quit | `tests/studio_e2e.py`, `tests/studio_love_e2e.py`; new `stop_job` on quit in `studio/app.lua` (needs PTY evidence in CI) | implemented; verify in CI PTY run |
| Studio settings/drafts/workspace | Serialized Lua data in empty environment; fields validated/dropped; explicit recovery never silently writes to disk | `tests/test_studio.lua` | enforced by test (pre-existing) |
| Terminal rendering of untrusted text | Log/list/table/virtual-list/editor content is sanitized so C0/DEL controls become visible markers; untrusted strings never emit raw escape sequences through styled spans | `tests/test_components.lua`, `tests/test_logviewer_app.lua`, `tests/test_dbexplorer_app.lua`, `tests/test_accessibility.lua`; Unicode sanitize fast path covered by `tests/test_unicode.lua` | enforced by test; review Unicode/control edge cases |
| Clipboard / OSC 52 (`termlib.caps`, `App:copy`, Studio `copy`) | Deny by default; only sends OSC 52 when the user sets `TERMLIB_OSC52=allow`; Studio `copy` is explicit (`Alt-C`/palette) and reports denial; paste is terminal bracketed paste handled by widgets | `tests/test_caps.lua` (policy + OSC 52 bytes); Studio copy path is new | policy enforced; Studio copy PTY evidence pending |
| OSC 8 hyperlinks, kitty keyboard, focus events | Capability-gated in `termlib.caps`; application decides whether to emit links; no clipboard readback API | `tests/test_caps.lua` | preserve |
| Input parser (`src/termlib/input.lua`) | Parses untrusted terminal bytes; linear cursor, bounded paste handling, split-sequence retention; no command execution | `tests/test_input.lua` (including large plain chunk and split paste marker) | hand off for fuzzing/bounds review |
| LuaMake toolchain discovery (`luamake/toolchain.lua`) | `which()` scans PATH in Lua; a non-executable file in PATH is returned like `command -v` and fails at exec; toolchain identity uses compiler path/size/mtime/version and dynamic wrapper re-probing; cached probes live in project `.luamake` | `tests/test_native.lua` (compiler identity, CPATH env invalidation, no-op untouched) | hand off: PATH scan semantics and probe-cache trust need adversarial review |
| Package extraction and native LuaNC runtime | LuaNC dynamic cache refuses group/world-writable directories; dynamic modules validated by content hash; strict AOT lacks `package.path` (L-007); dynamic runtime invokes the host C compiler by design | `compiler/tests/run_dynamic_cache_tests.lua`, Q11 focused evidence | experimental/opt-in; out of conventional certification scope |
| Terminal ports / platform | POSIX shell, `stty`, `find`, `tar` are required where used; Windows is not supported by LuaMake; Android/Termux uses `/system/bin/sh` fallback for generated launchers | `docs/process.md`, `docs/dependencies.md`, matrix CI | documented limitation |

## New in this round (review focus)

1. `tools/dist.lua`: `safe_member`/manifest validation, upgrade orphan removal,
   archive member exclusion fix; `tests/dist_product.py` adversarial manifest
   checks. Review whether uninstall/install can be made transactional for the
   Lua installer (the native C installer already is; the Lua installer copies
   in place and repairs on reinstall).
2. `tools/native_install.c`: `valid_member` validation in manifest load and
   uninstall two-pass validation. Needs independent review and native CI
   rerun (no local heavy native build was performed).
3. `shared/process.lua`: shared per-process temp directory and `Job:cleanup`
   behavior; verify permissions, concurrent jobs, and cleanup on abnormal
   exits (a job that is never cleaned leaves the base directory until process
   exit).
4. `studio/app.lua`: `Alt-C`/palette copy via OSC 52 (policy deny by
   default), and `stop_job` on quit; verify no clipboard data is sent under
   the default policy and that quit cannot leave a child process alive.
5. `luamake/toolchain.lua`: pure-Lua PATH scan and lazy host probes; confirm
   semantics on restricted PATH/Windows/MSYS environments and cache
   invalidation under toolchain replacement.
6. `src/termlib/input.lua` / `unicode.lua`: linear parser and bounded split
   cache; fuzz malformed UTF-8, huge pastes and control bytes.

## Handoff to the dedicated security review front

Owner/front: Quality Lab security profile (`feat/quality-lab`,
`quality/security/audit.lua`, reports under `quality/reports/`), coordinated
through the integration/Quality Lab handoff process. Preserve Q9 historical
verdicts and Q11 focused Linux x86-64 evidence; do not rewrite them.

Requested review scope (not a certification request):

- Adversarial tests for manifest path traversal/duplicates/symlinks in
  `tools/dist.lua` and `tools/native_install.c` (install, upgrade, rollback,
  uninstall, verify).
- Re-run `tests/dist_product.py`, `tools/dist_native_check.sh` (CI/native),
  `python3 tests/reference_apps.py`, `python3 tools/check_product_budgets.py`,
  and the Studio PTY suites on the integrated candidate.
- Review the process-engine temp directory/cleanup changes and Studio
  clipboard/cancellation policy; confirm no default-policy clipboard write
  and no orphan processes.
- Review toolchain PATH scan/probe cache and input parser fuzz bounds.
- Record findings separately; functional tests in this branch must not be
  presented as security certification.

No security certification, penetration-test result, or full-ecosystem
acceptance is claimed by this document or by the product tests.
