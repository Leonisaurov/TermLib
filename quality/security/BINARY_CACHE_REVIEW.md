# Binary formats and executable-cache security review

Candidate: `007d5f4` (standalone LuaNC, DYNABI 6). This review covers
`LNCJIT1`, `LNCBIN1`, PUC Lua 5.4 binary chunk translation and both persistent
caches. It is defensive source review plus bounded tests; it is not a proof
of exploit absence.

## 1. Evidence and trust model

- Generated native blobs are executable code. They are loaded from a private
  user cache or installed by the in-process fast compiler. A matching ABI
  signature is **compatibility**, not authenticity; a full content hash in a
  `.hash` sidecar detects corruption/incomplete publication but is not a
  cryptographic signature. A same-user writer able to replace both blob and
  `.hash` already has code-execution authority as that user.
- Cache directories must be owned by the current user and not group/world
  writable (`lnc_cache_private`); directories are created `0700`; symlinks to
  group/world-writable directories are refused because `stat` evaluates the
  target's owner/mode. World-writable and symlink-laundered dynamic caches
  are rejected by runtime probes.
- `LUANC_FASTLIB` and the compiler command/env are trusted configuration;
  environments controlled by an attacker are outside the intended threat
  model for a program that already executes untrusted Lua/native code.

## 2. LNCJIT1 native program blobs

Source: `compiler/src/luanc/backend/x64/emit.lua` (producer) and
`compiler/src/luanc/backend/c/runtime/luanc_rt.c` `lnc_jit_install()` /
`lnc_jit_load_blob()` (consumer).

Format: 64-byte header `LNCJIT1\0` + version, code/data sizes, fixup count,
helper count, entry code/descriptor/mode/upvalue count, function-table
offset/count, source offset/length/kind; then code, data, function table and
fixup entries. The runtime initializes the 64 helper pointer slots, applies
absolute pointer fixups, then maps the region W^X as `PROT_READ|PROT_EXEC`.

Observed validation in `lnc_jit_install()`:

- Rejects length `< 64`, wrong magic, version != 1, helper count mismatch.
- Rejects `code_size & 7 != 0`, `data_size < helper_count*8`, entry mode > 1,
  entry code >= code_size, entry descriptor/table/source bounds, truncated
  bodies (including `nfixups*16`), bad fixup offsets (`off+8 > data_size`),
  and unknown fixup kinds.
- Initializes helper slots from the runtime's own table (not from the blob),
  so a blob cannot choose helper addresses through the data table; fixups
  may point within the mapping or to the program node.

Hardening opportunities (`SEC-003`):

- Use 64-bit arithmetic/overflow checks for every offset/count addition
  (`entry_desc + 64`, `ftab_off + nfuncs*16`, etc.) before comparing with
  `data_size`.
- Validate natural alignment of descriptor/function-table/fixup offsets and
  reject overlapping metadata where appropriate.
- The loader is reachable only through the private cache/trusted emitter
  currently; malformed cache pairs are rejected by content hash before this
  parser. Hardening is still recommended because this parses native code.

## 3. LNCBIN1 serialized function snapshots

Source: `lnc_jit_fast_dump_compile` / `lnc_load_binary` in `luanc_rt.c` and
`fastlib.lua` `op == "dump"`; header is standard 31-byte Lua 5.4 signature
plus `LNCBIN1\0` and little-endian fields (flags, source kind, target function
id, source length, chunk-name length, source bytes, chunk name).

Observed checks:

- Rejects buffers shorter than 59 bytes/truncated length/name bounds;
  rejects kind outside `{0,1,2}`; target id/name-source recompiled in process
  through the fast compiler; stripped flag controls stripping debug metadata.
- Source is recompiled to IR/native code; never interpreted; a failed
  recompilation returns an error rather than loading.
- Historical kind 1 wrapper snapshots remain accepted; kind 2 is raw source
  main function with `_ENV` upvalue.
- Residual documented limit: a function loaded from a standard PUC binary
  chunk has no source text and cannot be re-dumped (`L-026`); this is a
  format capability limit, not a bypass.

Bounded mutation test (`fuzz_binary.lua`) generates deterministic corrupted
LNCBIN1 inputs (truncations, byte flips, inserts/deletes, prefixes) and calls
`load(..., "b")` in a dynamic host, requiring no crash/timeout and preserving
any failing input for reproduction.

## 4. PUC Lua 5.4 binary chunk translation

Source: `compiler/src/luanc/backend/x64/undump.lua`, invoked by fastlib for
standard PUC binary chunks. The translation parses the official little-endian
8-byte integer/number layout from a hash-pinned PUC 5.4 fixture, builds IR,
runs `verify.verify_all`, then emits native LNCJIT1 code. There is no PUC
bytecode interpreter or VM in the artifact; native code executes.

Bounds observed in `undump.lua`: `take(n)` checks remaining length for every
byte slice; `load_unsized()`/`load_string()` read size-prefixed strings with
bounds checks; function/constant/upvalue/line counts are consumed from bytes
and slices are bounds-checked before access; errors are caught and rendered
as load errors. `fuzz_binary.lua` mutates PUC fixtures with deterministic
truncation/byte corruption/insertions and exercises `load(..., "b")` in a
dynamic process under normal and ASan/UBSan builds. A malformed input is
expected to return `nil, err` or a valid function (if mutation remains
syntactically meaningful), never to crash or hang; failing inputs are saved.

## 5. Dynamic chunk cache and fastlib cache

| Property | Observed implementation |
| --- | --- |
| Chunk cache location | `LUANC_DYNCACHE` or `$XDG_CACHE_HOME/luanc/dynamic` / `~/.cache/luanc/dynamic` |
| Ownership/mode | `lnc_cache_private`: directory, same uid, no group/world write; chmod 0700 if merely readable; refuse otherwise; refuses symlink to world-writable target via stat |
| Key identity | `DYNABI`, runtime signature, x64 format marker, raw chunk name, compiler command identity (file content of named compiler), `CC`, `LUANC_CFLAGS`, `LUANC_OPTIMIZE`, `LUANC_DYNLINK`, OS, CPU arch, full chunk bytes |
| Integrity | Full content hash written to `<key>.hash`; blob trusted only when `.hash` matches `hash64(blob)`; missing/corrupt hash rejects and rebuilds natively |
| Publication | Write temp blob, rename blob, recompute hash from published file, atomically write hash; readers ignore temp/incomplete; concurrent and interrupted publication tested |
| Failure handling | Corrupt/truncated/foreign blob rejected; direct path rebuilds in process without external CLI invocation; fallback path rebuilds ELF module |
| Fastlib cache | `$XDG_CACHE_HOME/luanc/fastlib/fast-<key>.so`; key includes `DYNABI`, runtime signature, compiler command content and compiler source-tree content; loaded with `dlopen` after ABI/runtime signature checks |
| Fastlib integrity gap | No full-content `.hash` sidecar verification before `dlopen`; same-user/private-cache trust assumption (`SEC-002`) |
| Storage budget | **None**: content-addressed cache grows without eviction/pruning/budget; manual deletion safe (L-035). Bounded probe quantifies linear growth; official constructs workload measured separately (L-038) |
| Cleanup | No automatic cleanup; interrupted writers can leave unusable `tmp-*` files (ignored); operator must clean/quota private cache |

## 6. Resource exhaustion and failure behaviour

- A private executable cache is a disk/inode consumer; unique runtime chunks
  create two cache files each (blob + hash), plus possible fastlib/tmp files.
  There is no configurable max bytes/files, eviction policy or compile quota.
  A bounded probe (`resource_probe.lua`) measures growth for a fixed number
  of unique chunks, file-descriptor boundedness, mapping release after GC,
  retained mappings with live closures, and catchable stack overflow.
- The official `constructs` workload is the large-scale stress case
  (owner-reported 206,780 loads / ~205k unique chunks / ~1.6 GB cache); the
  independent Q12 L-038 probe measures elapsed, peak RSS, cache files/bytes
  and cleanup under the original 900 s budget without adding flags or
  increasing timeout.
- `LNCBIN1`/PUC parser inputs are bounded by the caller's input size and
  process timeouts; there is no explicit max chunk size/compile-time limit in
  `load`; an application accepting untrusted chunks must impose its own
  input/time/memory/disk limits. This is a documented architectural
  limitation (`SEC-001`, `SEC-004`), not an isolation mechanism.

## 7. Reproduction and artifacts

Executable evidence is produced by `quality/security/jit_audit.lua`,
`quality/security/fuzz_binary.lua`, `quality/security/resource_probe.lua`,
`quality/compiler/direct_backend.lua` and the L-038 probe in the dedicated
`security`/`q12` workflow runs. Findings and exact revision evidence are
tracked in `../reports/SECURITY_FINDINGS.md` and
`../reports/SECURITY_ASSESSMENT_007d5f4.md`.
