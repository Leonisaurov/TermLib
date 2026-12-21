# Checkpoints

Recoverable snapshots of each generation: no `.git` and no nested
checkpoints. Every archive is verified by SHA-256, and gen3/gen4/gen6-relay3/
gen6-final were restored into an isolated directory and had their test suite
executed there before being accepted.

New checkpoints are produced reproducibly with `tools/checkpoint.sh <name>`
(source-only archive, per-file manifest and archive checksum).

The gen1-gen5 and gen6-partial/relay2/relay3 archives are source only (no
build outputs, no caches). The `termlib-gen6-final.tar.gz` archive was frozen
from the working tree without the build-output exclusion: it contains 34
`build/` entries with 28 compiled artifacts (for example
`apps/notes/build/bin/notes` and `tests/__pycache__/*.pyc`). Its member hashes
match `termlib-gen6-final.manifest` and the restored suite passes (390), so it
is kept as the accepted G6 checkpoint; the extra files are inert on restore.

| Checkpoint | Files | Tests on restore | SHA-256 |
| --- | ---: | ---: | --- |
| `termlib-gen1-baseline.tar.gz` | 60 | (pre-suite layout) | `54bf03594c4f7690f5a9f4c37ff1f8d1c6059653f81c33b0fd7e316b19a1fa35` |
| `termlib-gen2-baseline.tar.gz` | - | 204 | `aa982dc04445a4818ec5d8c31bc42a0ab9e61702c95525d3084e0e68673dc4d4` |
| `termlib-gen3-baseline.tar.gz` | - | 267 | `b5d7853402b9dac10bf45ef36caf768d7645950be53a560d571dbebaef29f363` |
| `termlib-gen4-baseline.tar.gz` | 150 | 289 | `99b2dbae22596dc8bc4d7e51c8d342a629655d60bb62b9d68846fa6aaeaf92b6` |
| `termlib-gen5-partial.tar.gz` | 208 | 297 (current tree) | `05439811d0fb5ae258b1741258e389b5946c535a2f6a5ef1f64329443004c0bc` |
| `termlib-gen5-packages.tar.gz` | 215 | 297+ (package work) | `ba975224b984d6a36ec71f9b3781902f57e0e449071c8cf6609f2700ab24470d` |
| `termlib-gen5-relay2.tar.gz` | 222 | 328 (current tree) | `0527364d08004cf60c25582ea7d46abe3d7e715477e42067a67c8cc0f34ce79f` |
| `termlib-gen6-partial.tar.gz` | 206 | 352 (current tree) | `ad93b637627eef379605cca3a0afef7b32921c3e389e74f385f5eabdddc4a3a1` |
| `termlib-gen6-relay2.tar.gz` | 208 | 359 (current tree) | `7baf30b3460764e16fcc424759aae601426a609ca095019e2cf59bb1c402276d` |
| `termlib-gen6-relay3.tar.gz` | 239 | 363 (restored and executed) | `b36e5a66c36a9956d73e6a808e8c59b8a8cbd4d09abe41e02465c7b4ae4fd2a5` |
| `termlib-gen6-final.tar.gz` | 253 | 390 (restored and executed) | `0faf87454eb13b2897473e9d14e93b43b5259afad5b6c63b5d134f097f5094f9` |
| `termlib-gen7-final.tar.gz` | 258 | 455 (restored and executed) | `c4c353ca5a1afffdad11953577f3868de811e5052d4748141b4403654a9dfd3b` |
| `termlib-gen8-relay.tar.gz` | 265 | 478 (restored and executed) | `614974581f38cf40c1ffe207cf1686e22755ad0f7aa0c530ef2fdd6784a7513a` |
| `termlib-gen8-consolidated.tar.gz` | 332 | 619 (restored and executed) | `16fed271b079b2f946a28e6d8db43ed6396914281ce6c9c5effab4f36f1f68c0` |
| `termlib-g8-final.tar.gz` | 335 | 635 (restored and executed) | `37cf91619abc3f37cf8944a93a8cefb2c3166ca7c20cc9f57b9482f07862381a` |

The gen4 archive also ships `termlib-gen4-baseline.manifest` (per-file
SHA-256, 150 entries) and `termlib-gen4-baseline.tar.gz.sha256`.

The generation-6 partial checkpoint is a recovery snapshot of the working
tree taken at the start of the G6 relay, before consolidating the uncommitted
work (`luamake/build.lua`, `tests/test_native.lua`). It ships
`termlib-gen6-partial.manifest` (per-file SHA-256, 206 entries) and
`termlib-gen6-partial.tar.gz.sha256`; the archive itself is local-only, like
the other `.tar.gz` files.

The relay-2 checkpoint protects the uncommitted benchmark harness and the
util/cache optimizations before they were audited and committed. It ships
`termlib-gen6-relay2.manifest` (208 entries) and
`termlib-gen6-relay2.tar.gz.sha256`.

The generation-5 partial checkpoint is a recovery snapshot of the working
tree taken before consolidating the uncommitted generation-5 work (source
only, same exclusions). `termlib-gen5-partial.patch` holds the tracked-file
diff and `termlib-gen5-partial.tar.gz.sha256` the checksum. The generation-5
state was later organized into commits; the archive stays as the pre-commit
recovery point.

## Restore

```sh
mkdir -p /path/to/restore
tar -xzf checkpoints/termlib-gen4-baseline.tar.gz -C /path/to/restore
cd /path/to/restore && lua5.4 tests/run.lua   # 289 passed, 0 failed
```

Or compare against the current tree:

```sh
diff -r /path/to/restore . --exclude=build --exclude=.git --exclude=.luamake --exclude=.xmake --exclude=checkpoints
```

## Generation-3 count discrepancy (resolved)

A generation-4 handoff report claimed the G3 checkpoint restored with 204
tests, while G3 had delivered 267. Investigated in generation 5:

- the G3 archive hash matches the recorded `b5d78534…ef29f363`;
- restored and executed with `lua5.4 tests/run.lua`: **267 passed, 0 failed**.

The checkpoint is correct: the 204 figure belongs to generation 2 (the G2
archive restores the 204-test suite). No files or tests were lost; the report
was wrong.

The project itself is tracked by the local git repository in this directory
(no remote is configured or touched).
