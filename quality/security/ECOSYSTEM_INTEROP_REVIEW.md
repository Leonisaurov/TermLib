# Ecosystem and Interop security review

Scope: defensive static review of the broader TermLib ecosystem and the
Interop SDK, using the Q11-validated integration tree `79b4cc0`
(code `eb797c0`, Interop SDK ABI 1, runtime `e15efcb726b4e995`, header
`ce4f032c1d64eb6c`) and the standalone candidate `007d5f4` for the new
direct-native compiler. Evidence includes `quality/security/ecosystem_audit.sh`,
the Q11 evidence already committed under `quality/reports/q11-evidence/`, and
the Security Lab probes in this round. Q9/Q11 verdicts and evidence are
preserved.

## 1. Interop SDK and native modules

Reviewed contracts and static markers:

- ABI/runtime identity checks in `compiler/interop` and the runtime reject
  modules built with a different `DYNABI` or different runtime signature
  (`incompatible native module ABI` / `different LuaNC runtime`) before native
  entry points execute.
- Per-state ownership and lock discipline in the Interop SDK (`lnc_api.c`):
  process-wide AOT/coroutine registries are synchronized (pthread/SRWLOCK),
  frames/closures/xpcall handlers are rooted across GC, and state teardown is
  exercised by the Q11 Interop suite. Q11 evidence: gcc/clang 25/25, ASan/UBSan
  25/25 with and without GC stress 50, install/relocate 8/8, artifact audit
  pass; QA-033 (lume ASan UAF) was corrected with executed evidence.
- **Trust boundary:** native modules are code, not data. A checked ABI string
  and runtime signature prevent accidental mixing, not a malicious `.so`.
  `dlopen`/package loader execution is equivalent to running native code with
  the process user's privileges; native extensions are not sandboxed
  (`SEC-006`). Dynamic cache permissions and content hashes protect against
  other users/corruption, not same-user code replacement.
- No new Interop code changes occurred after Q11; this round performs source
  audit and reuses Q11 executed sanitizer/functional evidence instead of
  repeating the full campaign (per scope discipline). Any future Interop
  change requires a fresh targeted run.

Residual limitations from the repository documentation: no PUC-Lua C API
compatibility (D-015); general userdata/finalizers and `package.loadlib` are
native-extension surfaces; LÖVE Android/physical device validation remains
separate. Read `compiler/docs/EXTENSIONS.md` and `decisions.md` for the
contract.

## 2. LuaMake

- LuaMake reads project files (`xmake.lua`, manifests, lockfiles, package
  definitions) and runs configured compilers, linkers, scripts and package
  operations. Project files and configured tools are **trusted input**; a
  hostile project can execute code through the build configuration. This is
  the intended build-system model, not a sandbox.
- Cache integrity/incremental behavior is covered by existing suite/soak
  tests; the Q11/Q12 crypto/secret probes check data-as-code isolation and
  CLI secret non-echo.
- Hardening observation: remote-cache/package secrets must stay out of
  logs; existing `quality/security/audit.lua` tests CLI secret non-echo.
  Operators must isolate untrusted projects (separate user/container,
  read-only source, resource limits).

## 3. Studio and TermLib

- Studio opens local projects, spawns configured build/run and LSP processes,
  and reads/writes workspace files. Project content and external tool output
  are untrusted data for rendering, but executing configured tools is
  trusted-project behavior. Studio is not an OS sandbox; an opened malicious
  project can invoke configured toolchains/commands.
- TermLib is a pure-Lua TUI library. Terminal input/output and display width
  handling must treat bytes as data (no escape-sequence interpretation into
  host commands by the library itself), but the containing terminal emulator
  is part of the trusted computing base. TermLib does not isolate file,
  process or terminal capabilities; applications choose which resources to
  expose. Existing terminals/soak/PTY tests cover robustness, not hostile
  terminal-emulator isolation.
- No demonstrated vulnerability was found in static review; residual risk is
  the trusted-project/trusted-terminal model.

## 4. LÖVE Native

- LÖVE Native is **experimental and opt-in**. The authentic LÖVE engine and
  its native dependencies (SDL/SDL3 compat, OpenAL, freetype, modplug,
  theora/vorbis, etc.) process game assets and run game code natively. Assets
  and native libraries should be treated as untrusted input only where the
  application explicitly accepts untrusted games; the engine is not a sandbox.
- Q11 independently validated the authentic engine build, L1/L2/L3, video,
  virtual joystick and portable package on Linux x86-64; platform jobs on
  macOS/Windows/Linux ARM64 and LuaMake lifecycle are integration CI evidence,
  not independent lab execution. The `love-native-windows`/`macos` jobs pin
  packed native libraries; macOS packaging resolves Homebrew dylibs and
  ad-hoc codesigns. License/notice inclusion is checked by packaging scripts.
- Android NativeActivity AOT prototype is local-emulator evidence only; no
  physical Android/LÖVE Android security claim is made.

## 5. Distribution, installation and dependency provenance

- Conventional archives (`tools/dist.lua`) are reproducibly built from
  selected files with sorted members, normalized modes and SHA-256 manifests;
  install/uninstall operate on a user prefix and remove only recorded files.
- **Extraction boundary:** generated source archives are not a defense against
  hostile pre-existing filesystem objects; users extracting third-party or
  untrusted archives must apply OS path/symlink protections. The repository
  does not publish a signed release artifact in this round; no release/tag/
  main merge was performed.
- Dependency provenance: official Lua 5.4.9 test suite is hash-pinned by
  `quality/oracle/OFFICIAL.lock` and fetched, never vendored; the vendored
  LuaMake test copy carries provenance; Interop/LÖVE third-party libraries
  are external/system packages with explicit packaging/license handling.
  Rust/C native crates/libraries are not bundled by the standalone compiler
  except the C runtime code and host C compiler toolchain.
- CI supply-chain observations (`quality/security/ecosystem_audit.sh`):
  - Some workflows (`matrix.yml`, `luanc.yml`, `luanc-interop.yml`) do not
    declare top-level `permissions:`; repository default applies. Set
    `permissions: contents: read` for least privilege (`SEC-005`).
  - Third-party actions are referenced by tags rather than full commit SHAs
    (6 distinct references observed across audited workflows); pin to SHAs for
    supply-chain hardening (`SEC-005`).
  - No release/publish/merge-to-main workflow exists in the audited trees;
    publication requires explicit owner authorization.
  - Workflows triggered by PRs run repository code on GitHub-hosted runners;
    no secrets were observed in the audited workflows, but least-privilege
    permissions remain a hardening item.

## 6. Ecosystem findings summary

- `SEC-004` (architectural limitation): LuaNC/TermLib/LuaMake/Studio/LÖVE are
  not execution sandboxes; standard libraries and projects expose OS/process
  capabilities by design.
- `SEC-005` (low, hardening): CI workflows lack least-privilege top-level
  permissions in several files and actions are tag-pinned rather than
  SHA-pinned.
- `SEC-006` (architectural/trust): ABI/runtime checks and content hashes do
  not authenticate native modules or fastlib artifacts; native modules,
  project builds and loaded engine libraries are trusted code with process
  privileges.
- No confirmed critical/high ecosystem vulnerability was found in this
  focused source and CI review; this is not proof of absence, and
  LÖVE/Android/third-party native library fuzzing remains a separate future
  campaign. See `../reports/SECURITY_FINDINGS.md` for exact statuses and
  remediation requests.
