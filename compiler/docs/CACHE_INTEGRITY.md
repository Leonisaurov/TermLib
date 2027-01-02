# Native artifact cache integrity

The artifact and object cache now writes v3 entries as immutable
`<key>.v3.<sha256>.bin` blobs and a small `<key>.v3.ref` record. The blob is
written and hashed first; one atomic rename publishes the record. Readers
verify the recorded size, artifact magic, and SHA-256 before returning a hit.
Restore re-reads and hashes the bytes it will install, writes to a private
temporary sibling, then atomically replaces the destination. This keeps a
concurrent writer from changing bytes between `fetch` and use. Old `.bin` and
v2 cache entries are misses and remain untouched.

## Local verification

On Linux x86-64 with PUC Lua 5.4.9 and `cc`:

- `LUA=/tmp/luanc-puc54/lua-5.4.9/src/lua /tmp/luanc-puc54/lua-5.4.9/src/lua compiler/tests/run_tests.lua 'cache integrity'` — 2 passed. Covers same-size payload corruption with ELF magic preserved, output preservation on failed restore, legacy/v2 rejection without deletion, and four concurrent writers plus three readers.
- `LUA=/tmp/luanc-puc54/lua-5.4.9/src/lua /tmp/luanc-puc54/lua-5.4.9/src/lua compiler/tests/run_tests.lua` — 102 passed.
- An actual one-module `luanc build` cold build took 4407 ms. The unchanged cached build took 234 ms, reported `(cached)`, and produced the same runnable ELF hash: `7fef0fdb0bcac439783fc39eb6a944bd2e552fc06c5cf9cd994fcd69d90ef441` (`integrity-cli-ok`, `43`). A same-size one-byte cache mutation preserving `\177ELF` forced a rebuild in 468 ms; output hash and behavior matched.
- A 1 MiB local probe ran 20 verified fetch+restore pairs in 0.162671 s Lua-process CPU time; 20 plain copies took 0.033436 s. Total probe wall time was 1068 ms, including startup and SHA subprocesses. This is cache-I/O evidence, not a workload speed claim.

The cache safely misses if neither `sha256sum` nor `shasum` is available. This
verification covers Linux x86-64 only; hosted x64/ARM64 and other platform
rename/filesystem behavior remain unqualified. The pre-existing cache-key
algorithm is unchanged.
