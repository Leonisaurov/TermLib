# Native artifact cache integrity

The artifact and object cache writes v3 entries as immutable
`<key>.v3.<sha256>.bin` blobs and a small `<key>.v3.ref` record. The blob is
written and hashed first; one atomic rename publishes the record. Public
`fetch` verifies size, magic, and SHA-256 before returning a hit. Internal
build callers use `lookup` only to select a candidate; `restore` re-reads the
pointer, writes the candidate once to a private temporary sibling, hashes that
staged file, checks its size and artifact magic, then atomically replaces the
destination after confirming the pointer still names the same digest. This
keeps mutations between selection and restore from reaching the output while
avoiding a separate verify temporary file and its second write/hash. Old
`.bin` and v2 cache entries are misses and remain untouched.

The SHA-256 record detects accidental corruption and stale/torn data. It is
not an authenticity signature: an actor who can replace both a cache pointer
and its blob can supply a different self-consistent artifact. Cache directory
ownership and the existing source/toolchain-derived cache key remain part of
the trust boundary.

## Local verification

On Linux x86-64 with PUC Lua 5.4.9 and `cc`:

- `LUA=/tmp/luanc-puc54/lua-5.4.9/src/lua /tmp/luanc-puc54/lua-5.4.9/src/lua compiler/tests/run_tests.lua 'cache integrity'` — 3 passed. Covers same-size payload corruption with ELF magic preserved, mutation after fetch, pointer replacement between lookup and restore, output preservation on failed restore, legacy/v2 rejection without deletion, and four concurrent writers plus three readers.
- `LUA=/tmp/luanc-puc54/lua-5.4.9/src/lua /tmp/luanc-puc54/lua-5.4.9/src/lua compiler/tests/run_tests.lua` — 103 passed.
- An actual one-module `luanc build` cold build took 4407 ms. The unchanged cached build took 234 ms, reported `(cached)`, and produced the same runnable ELF hash: `7fef0fdb0bcac439783fc39eb6a944bd2e552fc06c5cf9cd994fcd69d90ef441` (`integrity-cli-ok`, `43`). A same-size one-byte cache mutation preserving `\177ELF` forced a rebuild in 468 ms; output hash and behavior matched.

## Warm native self-build cache profile

Compared the remote pre-optimization cache implementation at
`bd291a188fe4df1790522cba716768ac7ae4d017` with the candidate implementation
on the same Linux x86-64 host (kernel `6.18.64`, GCC `14.2.0`, PUC Lua
`5.4.9`). Each variant used its own fresh cache. Both native CLIs reported
`luanc 0.1.0-alpha.1 (native dynamic abi luanc-dynamic-7)`. The measured
command was the CLI compiling its own `tools/luanc.lua` with `--root src` to
the same per-variant output path. One cold run was 62.670 s baseline and
62.472 s candidate. Ten subsequent same-input runs per variant were executed
in five shuffled, counterbalanced blocks; wall-time samples in seconds were:

| baseline | candidate |
| ---: | ---: |
| 6.396 | 6.984 |
| 7.448 | 5.625 |
| 7.542 | 6.541 |
| 9.030 | 6.808 |
| 9.782 | 7.041 |
| 6.518 | 7.540 |
| 12.665 | 10.125 |
| 7.783 | 7.380 |
| 6.382 | 7.505 |
| 7.020 | 6.801 |

The medians were 7.495 s baseline and 7.0125 s candidate (6.4% lower for
this one host/workload), with large and overlapping run-to-run variation.
Treat this timing as directional, not a general speed claim. The structural
profile was clearer: `strace -f -e trace=execve` on one warm run recorded 94
`sha256sum` subprocesses on baseline and 32 on candidate, while both recorded
zero C compile (`cc ... -c`) invocations. Warm builds still relink, so this
does not measure a whole-artifact cache hit. A representative compiled Lua
program printed `cache-verified\t42` in both variants; its stdout SHA-256 was
`990e535fc9c79e2df8ce2edd2ef332f1fc960f7c07188a10ea9604c8906adc5d` in both.
The self-built CLI binary hashes differ as expected because the candidate
contains the changed cache implementation; both `version` outputs matched.

`luamake -F build studio` is not a direct benchmark for this change: its
build path uses `luamake.cache` (`luamake/build.lua`) and the LuaMake `studio`
target, not `luanc.cache`. No Studio timing is attributed to this cache
optimization.
- A 1 MiB local probe ran 20 verified fetch+restore pairs in 0.162671 s Lua-process CPU time; 20 plain copies took 0.033436 s. Total probe wall time was 1068 ms, including startup and SHA subprocesses. This is cache-I/O evidence, not a workload speed claim.

The cache safely misses if neither `sha256sum` nor `shasum` is available. This
verification covers Linux x86-64 only; hosted x64/ARM64 and other platform
rename/filesystem behavior remain unqualified. The pre-existing cache-key
algorithm is unchanged.
