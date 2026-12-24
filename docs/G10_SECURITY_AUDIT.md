# G10 security audit: data, scripts, caches and native modules

Each row states what is enforced, how it is verified and the honest verdict.
PASS means there is a current test; PARTIAL means the guarantee has a known
edge that is documented, not hidden.

## Serialized data vs executable scripts

| Area | Guarantee | Evidence | Verdict |
| --- | --- | --- | --- |
| Cache, lockfile, repository index, install results | loaded as a text chunk in an **empty environment**: no global, library or host function is reachable; a non-table result is rejected | `tests/test_evaluator.lua`, `luamake/evaluator.lua` | PASS |
| Lua 5.2 specifically | the loader is chosen by `setfenv`, not `loadstring` (5.2 ships the deprecated name without `setfenv`, which used to run data in the global environment) | six-family matrix; the 5.2 failure that found it | PASS |
| User build scripts (`xmake.lua`, package definitions) | executable **by design**, but in a sandbox environment (`load(..., env)` on 5.2+, `setfenv` on 5.1/LuaJIT) | `test_evaluator`, `test_luamake`, `test_package` | PASS |
| Syntax checks | parse only; the chunk is never executed | `test_evaluator` (`check` does not run the file) | PASS |

## Artifact identity and cache integrity

| Area | Guarantee | Evidence | Verdict |
| --- | --- | --- | --- |
| Object cache | content-addressed entries, exact action identity, atomic publish, integrity check on reuse, LRU budget | `test_objcache` | PASS |
| Portable keys | checkout paths normalized; the compiler is identified by family, name, triple and version, not its path | `test_objcache` cross-checkout | PASS |
| Remote cache | immutable envelopes, validated downloads (identity, sizes, rolling hash, SHA-256), never fails a build | `test_remote_cache` | PASS |
| Remote authenticity | HMAC-SHA256 over the metadata, constant-time tag comparison, forged entries rejected | `test_remote_cache` (RFC 4231 vectors, early-exit test) | PASS |
| Secret handling | the secret and URL credentials never appear in descriptions or reports | `test_remote_cache` | PASS |
| Isolation | caches with different secrets do not share entries | `test_remote_cache` | PASS |
| Package archives | SHA-256 of the downloaded archive is verified before extraction; unsafe tar members are rejected | `test_package` | PASS |

## Filesystem, permissions and process paths

| Area | Guarantee | Evidence | Verdict |
| --- | --- | --- | --- |
| Paths with spaces, quotes, unicode, `$HOME`, metacharacters | every command quotes its arguments; the stress campaign builds repeatedly in adversarial directories | `tests/stress_paths.lua` | PASS |
| Destructive operations | `rm`/`tryrm` stay inside the working directory (`util.remove_all(path, root)`); install/uninstall touch only the prefix they were given | `test_luamake`, `test_package` | PASS |
| Process cancellation | the process group is signalled only when the job is its leader; descendants that leave the group are outside the guarantee | `test_process`, `docs/process.md` | PARTIAL (documented) |
| Object cache directory | sensitive files are written with the user's umask; there is no group/world-writable check on the local cache root | - | PARTIAL: the LuaNC dynamic cache refuses group/world-writable directories, the LuaMake object cache does not yet |

## Native modules and the LuaNC runtime

| Area | Guarantee | Evidence | Verdict |
| --- | --- | --- | --- |
| Dynamic module identity | cache key includes compiler content, runtime and ABI; a module built by another runtime or ABI is refused | `compiler/tests/run_dynamic_cache_tests.lua` | PASS |
| Corrupted dynamic module | rejected by its full content hash and rebuilt once | same | PASS |
| Cache permissions | a group/world-writable dynamic cache directory is refused | same | PASS |
| Search path | `package.path` is deliberately absent in strict AOT (L-007); dynamic `require` cannot find uncompiled modules | `tools/g10_native_contract.lua`: the one remaining native contract failure | PARTIAL (documented LuaNC limitation) |
| Data vs scripts in the native runtime | the same evaluator contract runs natively; `--run-script` executes an explicit file, not arbitrary text | `tools/g10_native_contract.lua` | PASS |

## Verdict

No silent capability was found: every remaining gap is a documented limitation
with a test or a measured failure, not an unverified claim. The two partial
items are the process-group descendant edge and the object-cache permission
check; the LuaNC search-path limitation is the only one that blocks a native
contract check.
