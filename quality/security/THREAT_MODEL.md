# TermLib ecosystem security threat model (G13 / Q12 historical, Q13 update)

Revision status: this model was written for the Q12 standalone LuaNC
candidate `007d5f4` on `feat/lua-native-compiler` (DYNABI 6, runtime
`a709aa68cb8224ec`, header `a92937fb809c3c75`) and the Q11-validated
integration tree `79b4cc0` (code `eb797c0`, Interop SDK ABI 1, integrated
runtime `e15efcb726b4e995`, header `ce4f032c1d64eb6c`). Q13 re-evaluates
candidate `b9ef892` (same DYNABI 6, runtime `e6489cbde9343099`, header
`14a3c3488b6d6ac6`) with product-engineering `133a110`; the additions below
cover the bounded chunk cache and AArch64 backend. It is a defensive model,
not an exploitation guide.

Q13 deltas: the chunk cache now has a default 16 MiB admission budget
(`LUANC_DYNCACHE_BUDGET`, `0` = memory-only) and reports bounded disk/files;
the default is not a per-chunk compile quota and retained closures still keep
RX mappings until GC (L-035). AArch64 direct-backend code uses AAPCS64, W^X
mapping and `__builtin___clear_cache`; AArch64/QEMU evidence is emulation,
not physical ARM64/Android validation and does not claim full ARM64
fastlib/dlopen dynamic loading. The fastlib executable cache is still
`dlopen`ed without a full-content hash (`SEC-002` open); CI/ecosystem static
review remains revision-specific. No sandbox or authenticity claim changes.

## 1. Security model summary

**LuaNC is not a sandbox or an execution-isolation mechanism.** It compiles
and executes Lua programs and native extensions with the privileges of the
host process and user. The distinction is explicit:

| Layer | Question answered | Not implied |
| --- | --- | --- |
| Compiler/runtime memory safety | Can malformed or adversarial source, binary chunks, IR or cache input corrupt the compiler/runtime process? | It does not restrict what valid Lua code can do to files, processes or the OS |
| Application permissions | What may this program read/write/spawn under the OS user and application policy? | The runtime does not enforce an application sandbox or capability policy |
| Execution isolation | Can two mutually distrusting programs share one runtime process/state? | A LuaNC state, native module or JIT mapping is not a security boundary (one heap, shared process memory) |

The standard libraries expose `os.execute`, `io`, file operations, process
spawning and `io.popen`; native modules (Interop SDK or C extensions) run as
native code. Untrusted Lua or untrusted native modules must not be executed
in a security-sensitive process unless the application supplies its own
isolation (OS sandbox, container, separate unprivileged user/VM, seccomp,
`rlimit`s, read-only filesystem, etc.) and accepts the native attack surface.

## 2. Components and trust boundaries

| Component | Trusted inputs / assumptions | Untrusted or adversarial inputs | Privileged operations / artifacts |
| --- | --- | --- | --- |
| LuaNC frontend/IR/optimizer | Compiler source and build toolchain | Parsed Lua source from arbitrary files/chunks; malformed tokens; deeply nested syntax; huge literals | Generates IR/C/x86-64; errors must not crash/hang/corrupt memory |
| LuaNC C backend & runtime | Pinned source tree, compiler flags, host C compiler | Generated C data derived from untrusted Lua source; malformed binary chunks; hostile environment variables only if attacker controls process env | Builds native executable; executes generated code; allocates stack/heap/GC objects |
| Direct x86-64 backend (`007d5f4`) | Internal IR verifier and emitter; trusted cache directory; trusted `LUANC_*` configuration | Malformed source/binary decoded to IR, then emitted as machine code; crafted cache metadata if attacker can write the user cache | Writes/mprotects RX executable mappings; calls runtime helpers through fixed helper table; maps/blobs and unmaps on closure sweep or state close |
| Strict AOT | Build-time source; no runtime code loading | Runtime `load`/`loadfile`/`dofile` of non-literal chunks and `string.dump` must be refused (contract, not a sandbox) | Native executable, no JIT/dynamic loader required; still has full OS/standard-library access |
| Native Dynamic | Local private cache (`0700`, owner checked), `LUANC_BIN`/`LUANC_RUNTIME_DIR`/`LUANC_SRC`/`LUANC_FASTLIB`/`LUANC_CFLAGS`/`CC` trusted configuration, `load` of caller-provided chunks under application policy | Untrusted runtime source chunks, reader functions, PUC 5.4 binary chunks, LuaNC LNCBIN1 snapshots, malformed chunks, untrusted cache content if same-user process compromised | Spawns native CLI for fastlib build/fallback, maps LNCJIT1 blobs RX, `dlopen`s fastlib/ELF fallback modules, persists executable cache blobs |
| LNCJIT1 blobs | Produced by trusted compiler fastlib/emitter; cache file integrity verified by `.hash` sidecar; private cache directory | Corrupted, truncated, incomplete or replaced cache files; crafted blobs only if attacker can write the user cache (same-user trust) | Anonymous RW→RX `mmap` mapping; helper function pointer table initialized by runtime; machine code executes in process |
| LNCBIN1 snapshots | LuaNC `string.dump` format, 31-byte Lua 5.4 header + versioned body | Truncated/corrupted snapshots, invalid target ids/kind/source lengths, malformed recompilation source | Parsed in runtime/fastlib; recompiled natively; returns errors, must not read/write out of bounds |
| PUC Lua 5.4 binary chunks | Standard 5.4 little-endian 8-byte layout; translation is IR→native, never interpreted | Malformed bytecode headers/prototypes/constants/upvalues/instructions, huge counts, truncation, mutations | Parsed by `x64/undump.lua`, verified/emitted natively; no PUC VM/interpreter is embedded |
| Fast compiler module (`fastlib`) | Built once from pinned compiler source into private `$XDG_CACHE_HOME/luanc/fastlib`; loaded by `dlopen` with ABI/runtime signature checks | Source tree mutations before build; cache corruption; same-user cache replacement; environment overrides | Native `.so` executed in-process; contains parser/resolver/lower/verify/emit; builds chunks and LNCJIT1 blobs |
| Persistent compilation caches | Owned by user, private (0700 / no group-world write); content-addressed naming; full-content hash check for chunk blobs; no automatic pruning/budget | Corruption, partial writes, concurrent writers, disk/inode exhaustion, same-user tampering (hash is integrity, not authenticity) | Executable cache entries are code-equivalent secrets/trusted state; cache must be private; creating/removing cache consumes disk/inodes |
| Garbage collector | Mark-and-sweep state; roots include stack, frames, registry, upvalues, closures, JIT index; finalizers run at state close | Cycles, weak tables, finalizer resurrection/errors, reentrant finalizers, closure release during sweep, huge allocation/GC-stress | Owns object lifetimes; releasing a JIT program unmaps code only after its last closure is swept; bugs = UAF/double-free/mapped-code lifetime errors |
| Interop SDK / native modules (`eb797c0` / `79b4cc0`) | Native modules are trusted code loaded by application; SDK ABI version 1 and runtime signature checked for compatibility; module caches private | Malicious or incompatible `.so`, forged ABI/runtime symbols, misuse of callbacks/finalizers/threads, untrusted C extensions | `dlopen`/`dlsym` executes arbitrary native code with process privileges; threading locks, GC roots/userdata/finalizers must be lifetime-safe; ABI check is compatibility, not authentication |
| LuaMake | Project files (`xmake.lua`, manifests, dependency/config files) are trusted; configured compilers/scripts are trusted | Malicious project repositories, dependency manifests, path names, remote cache responses/secrets, hostile command flags | Runs compilers/linkers/processes, reads/writes build/cache paths, install/package/uninstall files; shell/process invocation boundary |
| Studio | Trusted local workspace/project files; configured LSP/tools trusted | Opened project files, terminal input/output escape sequences, external tool output, LSP responses | Spawns build/run/LSP processes, reads/writes workspace files, renders untrusted text to a terminal |
| TermLib | Trusted application code; terminal input/output data is data | Escape sequences, malformed UTF-8/width tables, huge input, clipboard unavailable/out of scope | Pure Lua TUI rendering/input; no OS sandbox; sanitization helpers are not a full terminal policy |
| LÖVE Native (experimental/opt-in) | Game project/assets and native dependencies are trusted; authentic LÖVE engine/third-party libraries | Untrusted game assets/archives (image/audio/font/video/zip/physfs parsers), hostile game Lua/native code, packaged dylibs/DLLs | Native SDL/OpenAL/decoder attack surface; packaged libraries and license manifests; not a sandbox |
| Distribution/release | Build sources, pinned dependencies, checksums, clean host environment | Corrupted or untrusted archives, path traversal on extraction, tampered binaries, stale hashes | Creates deterministic tar archives/manifests/SHA256SUMS; install/uninstall prefixes; release publication requires owner authorization |
| CI infrastructure | Repository code from trusted branches/PR policy; GitHub-hosted runners; actions | PR code, mutable action tags, workflow permission defaults, secret exposure, cache poisoning, resource-heavy jobs | Runs builds/tests with repository token/runner credentials; uploads artifacts; no release/publish step in audited workflows |

## 3. Trusted inputs, untrusted inputs, and assumptions

- **Trusted configuration**: `LUANC_BIN`, `LUANC_RUNTIME_DIR`, `LUANC_SRC`,
  `LUANC_FASTLIB`, `LUANC_CFLAGS`, `CC`, `LUANC_DYNCACHE`,
  `XDG_CACHE_HOME`, `HOME`, and the process's own filesystem. If an attacker
  controls these values or the same-user cache, they already can execute
  native code as that user; the runtime's owner/mode checks and content
  hashes defend against other users/corruption/incomplete writes, not
  same-user code execution.
- **Untrusted inputs in scope for memory-safety testing**: Lua source passed
  to `load`/`loadfile`/`dofile`, reader functions, PUC binary chunks, LuaNC
  LNCBIN1 snapshots, malformed/corrupted cache entries, malformed compiler
  project files (separately), network/remote assets only in dedicated
  components (LÖVE/engine).
- **Executable artifacts**: strict AOT executables, C-backend dynamic ELF
  modules, LNCJIT1 blobs (stored with `.so` suffix), fastlib `.so`, Interop
  native modules, LÖVE engine/packages, interpreter-free distribution
  binaries. All runtime-loaded code must be treated as trusted executable
  state with private ownership; signatures/ABI strings are compatibility
  checks, not authenticity proofs.
- **Privilege assumptions**: the compiler/runtime runs as an ordinary user;
  no setuid/privileged daemon; no network service in the runtime; native
  modules and generated code inherit all process privileges.
- **Resource assumptions**: no built-in memory/CPU/cache/disk quotas in
  Native Dynamic (documented L-035/L-038); operators must use OS-level
  limits (`ulimit`, cgroups, filesystem quotas, private temp/cache dirs,
  cleanup) when processing semi-trusted workloads; resource limits are not
  a sandbox.
- **Out of scope**: kernel/hardware attacks, speculative-execution side
  channels, physical device attacks, malicious same-user OS compromise,
  Docker-based testing, external network exploitation, and Android physical
  device/lifecycle behavior. No claim is made for AArch64 JIT security: no
  direct AArch64 backend exists at `007d5f4`; future ports must implement
  W^X and explicit instruction-cache synchronization and be re-audited.
