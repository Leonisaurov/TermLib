# luamake

`luamake` is a build tool written **entirely in Lua**. It executes
`xmake.lua`-style project files with a pure-Lua engine: no C core, no Lua C
modules, no external build system. xmake itself is a C program with an embedded
Lua runtime; this project needed a tool that is completely written in Lua, so
luamake was written for TermLib.

It builds pure-Lua projects and native C/C++ projects with gcc/clang, runs
tasks in parallel through the operating system, keeps content-hash incremental
state, and resolves packages with a lockfile.

## Invocation

```sh
lua bin/luamake [options] [task] [targets...]
./bin/luamake build            # the launcher is executable
```

| Task | Description |
| --- | --- |
| `init [--template lua|love-native] [DIR]` | create a conventional Lua project (`xmake.lua`, `main.lua`, `src/`, `tests/`, README) or the LÖVE Native template |
| `build` (default) | build targets (default ones, or the named ones) and their deps |
| `run` | build, then run the named targets (runs `on_run` for phony targets) |
| `test` | build and run every `test` target |
| `check` | parse every Lua source of the targets |
| `clean` | remove target output dirs and `.luamake/` |
| `install [DIR]` | build defaults and copy outputs under `DIR` (default `~/.local`) |
| `uninstall [DIR]` | remove installed outputs from a prefix |
| `package` | create `build/<project>-<version>.tar.gz` |
| `pkg <sub>` | package manager: `list`, `install`, `remove`, `update`, `clean` |
| `inspect` | project summary, targets and default run target (`--json` for automation) |
| `list` | targets, kinds, defaults, deps and files (`--json`) |
| `graph` | dependency graph (`--dot` for Graphviz, `--json` for nodes/edges) |
| `version`, `help` | |

Options:

| Option | Meaning |
| --- | --- |
| `-P, --project DIR` | project directory containing `xmake.lua` (default `.`) |
| `-v, --verbose` | verbose output (commands, up-to-date decisions) |
| `-F, --force` | rebuild even when up to date |
| `-n, --dry-run` | print what would be done |
| `-j N`, `--jobs=N` | run up to N build processes in parallel |
| `-k, --keep-going` | keep building independent targets after a failure |
| `-m, --mode NAME` | build mode (`debug`, `release`, …) |
| `--key=value` | set a project option (e.g. `--mode=debug`) |
| `--offline` | never touch the network during package resolution |
| `--repo URL` | add a package repository for this invocation |
| `--json` | machine-readable output for `inspect`, `list` and `graph` |
| `-h, --help` | usage |

Builds take an advisory lock (the `.luamake/lock` directory, created with an
atomic `mkdir`) so two luamake processes cannot write the same project at
once; stale locks (dead pid) are reclaimed. Package downloads and installs take
their own locks under `<cache>/locks/`, so projects sharing a package cache
(`LUAMAKE_PACKAGE_CACHE`) are serialized too.

## The xmake.lua DSL

`xmake.lua` is a normal Lua script executed with the build DSL plus the
standard library. Loops, variables and functions work:

```lua
set_project("termlib")
set_version("0.2.0")
add_includedirs("src")

for _, example in ipairs({ "hello", "demo" }) do
  target(example)
      set_kind("binary")
      add_files("examples/" .. example .. ".lua")
      set_outputdir("build/bin")
end
```

### Project scope

| Call | Meaning |
| --- | --- |
| `set_project(name)`, `set_version(v)` | project metadata |
| `set_languages(...)` | C/C++ standards (`c11`, `c++17`, …) applied to native compiles |
| `set_toolchains(name)` | project toolchain (`gcc`, `clang`) |
| `add_includedirs(...)` | `package.path` entries + `-I` dirs (project-wide before `target()`, target-scoped after) |
| `add_defines`, `add_cflags`, `add_cxxflags`, `add_ldflags`, `add_links`, `add_linkdirs`, `add_syslinks` | same scoping rule |
| `add_requires(...)` | package requirements (`"name constraint"`) |
| `add_repositories(...)` | package repositories (`"path"`, `"name URL"` or `"URL"`) |
| `includes(path)` | evaluate another `xmake.lua` (relative to the current file) |
| `option(name) ... option_end()` | project option: `set_default`, `set_values`, `set_description` |
| `rule(name) ... rule_end()` | define a rule: `set_extensions`, `on_build_file`, `on_link` |
| `is_os(name)`, `is_plat`, `is_arch(name)`, `is_mode(name)`, `get_config(name)` | configuration queries |
| `os.exec(cmd)`, `os.iorun(cmd)`, `os.host()`, `os.arch()` | script helpers |

### Target scope

`target(name)` starts a target and returns it. These calls work globally (on
the last target) or as methods (`target("x"):set_kind("binary")`):

| Call | Meaning |
| --- | --- |
| `set_kind(kind)` | `binary`, `static`, `shared`, `bundle`, `test`, `phony` (required) |
| `add_files(...)` / `remove_files(...)` | files or glob patterns (`"src/**.lua"`) |
| `add_deps(...)` | other targets, built first |
| `add_rules(...)` | rules from `rule()` |
| `add_includedirs`, `add_defines`, `add_cflags`, `add_cxxflags`, `add_ldflags`, `add_links`, `add_linkdirs`, `add_syslinks` | compile/link configuration |
| `set_languages(...)` | C/C++ standard for this target |
| `set_toolchains(name)` / `set_toolchain(name)` | gcc or clang |
| `set_basedir(dir)` | module base for bundles / copied trees (default `.`) |
| `set_outputdir(dir)` | output directory |
| `set_entryfile(file)`, `set_entrymodule(name)` | entry points |
| `set_default(bool)` | build by default |
| `on_run`, `on_build`, `on_link`, `on_config`, `on_install`, `on_clean` | hooks |
| `before_build`, `after_build`, `before_run`, `after_run` | hooks around tasks |

Hooks receive the target. `os.exec` raises on a failing command, `os.iorun`
returns output.

### File matching

Globs are matched against every file under the project directory: `*` within a
path segment, `**` across segments, `?` one character, `[...]` a class.
`src/**.lua` matches `src/a.lua` and `src/x/y.lua`; `src/*.lua` only the first.
Explicit paths are kept as written.

### Kinds and outputs

The kind is interpreted by the **source languages** of the target: a target
whose files are `.c/.cc/.cpp/.cxx` is native; otherwise it is a Lua target.

| Kind | Lua target | Native target |
| --- | --- | --- |
| `binary` | executable launcher `<outputdir>/<name>` | executable |
| `static` | copies the module tree to `<outputdir>` | `lib<name>.a` |
| `shared` | copies the tree to `<outputdir>/<name>/` | `lib<name>.so` |
| `bundle` | single file `<outputdir>/<name>.lua` with embedded `require` | – |
| `test` | runs test scripts (`entryfile` or every file) | – |
| `phony` | only hooks (`on_run`) | – |

Default output dirs: `build/bin` (binary), `build/lib` (libraries),
`build/tests` (test). `luamake run` runs binaries, test targets, or `on_run`.

### Native builds

- C with `gcc`/`clang`, C++ with `g++`/`clang++`; static archives with `ar`.
- Per-file object compilation into `<outputdir>/obj/<target>/`.
- `-MMD -MF` depfiles track header changes.
- `-fPIC` is added for shared libraries.
- Mode `debug` adds `-g -O0`; `release` (default) adds `-O2 -DNDEBUG`.
- Dependencies on native libraries are linked automatically, and their
  include dirs/defines are inherited (public dependency semantics).
- Toolchain priority: target > project > `CC`/`CXX` env > gcc > clang.

### Custom rules

```lua
rule("markdown")
    set_extensions(".md")
    on_build_file(function(target, sourcefile, opt)
        -- runs before the file is compiled/bundled
    end)
rule_end()
```

Rule hooks run for matching files of any target. A rule can also define
`on_plan_file` (declare extra link inputs at planning time) and `on_link`.
Rules are the extension mechanism for new languages: they can live outside
the project and be included by path. See [extensions.md](extensions.md).

### Code generators

`add_generator` is a luamake extension (not an Xmake API) for generated
sources with declared inputs and outputs:

```lua
target("app")
    add_files("src/main.c", "build/gen/parser.c")
    add_generator("parser", {
        inputs  = { "grammar/parser.y", "tools/bison-gen.sh" },
        outputs = { "build/gen/parser.c", "build/gen/parser.h" },
        command = { "sh", "tools/bison-gen.sh", "$(inputs)", "$(outputs)" },
        -- or: run = function(ctx) -- ctx.project/target/inputs/outputs (absolute)
        --     io.writefile(ctx.outputs[1], ...) end,
        signature = "v1", -- optional extra invalidation key
    })
```

- Outputs may be listed in `add_files` before they exist; the literal path
  is kept when a generator declares it.
- The generator runs before the target's compile tasks and its outputs are
  registered in `compile_commands.json` like any other source.
- Incremental: it is skipped only when the input contents, the command,
  the callback bytecode (where the interpreter can dump it), the declared
  `signature` and the output contents all match the cached entry.
- On failure (or a missing declared output) every declared output is
  removed, so a half-written artifact is never compiled.

## Incremental builds, cache and reproducibility

- Every compile task is signed by source content, previous depfile headers,
  flags, toolchain, mode and kind; link tasks by object signatures, link flags
  and dependency signatures.
- A target whose signature and outputs match is skipped.
- `.luamake/cache.lua` is written atomically (temp + rename) and only when
  its content changes; an interrupted build leaves either the old or the new
  cache, never a torn file. No-op builds do not rewrite `compile_commands.json`,
  generated config files, launchers or the cache.
- Toolchain probes (`cc --version`, target triple, prefix-map support) are
  cached in `.luamake/toolchain.lua`, keyed by the command and the compiler
  binary's path/size/nanosecond mtime. A no-op build therefore invokes **no
  compiler or linker**; replacing/upgrading a compiler or using a dynamic shell
  wrapper invalidates the probes and dependent signatures.
- `luamake package` archives the project's own top-level files (excluding
  `build/`, `.luamake/`, `.xmake/`, `.git/`, `checkpoints/`, `corpus/` and
  caches) with sorted members, fixed mtime/owner and normalized modes; two
  packages of the same tree are byte-identical and relocatable.
- Toolchain lookup scans `PATH` in Lua (`command -v` fallback only when not
  found); host `uname` is lazy and combined. Depfiles are tokenized by
  jumping between special bytes; source hashes/digests are computed once per
  file in one pass. Process jobs share one private temp directory per process
  and the scheduler backs off polling for long compiles.
- `tools/dist.lua install PREFIX` upgrades in place: files added/changed by
  the new tree are copied, files orphaned by it are removed only when the
  previous valid manifest recorded them, and user files are never touched.
  Manifest entries are validated as relative paths confined to the prefix on
  install, uninstall and verify; see
  [`SECURITY_BOUNDARIES.md`](SECURITY_BOUNDARIES.md).
- File lists are sorted and flags are emitted in a stable order, so builds are
  reproducible for the same inputs.
- `--force` ignores the cache.

### Object cache

`luamake --objcache` (or `LUAMAKE_OBJCACHE=1`) enables a content-addressed
object cache under `.luamake/objcache` (`--objcache-dir`, or
`LUAMAKE_OBJCACHE_DIR` for a shared cache):

- An entry is keyed by a SHA-256 identity over the compiler identity and
  version, the effective flags, defines, language standard, mode, target kind,
  environment that changes preprocessing (`CPATH`, `C_INCLUDE_PATH`,
  `SOURCE_DATE_EPOCH`, ...), the source content and the transitive header
  closure. Two files with the same content but different options never share
  an object. Debug builds (`-g`) also include the project root, because DWARF
  records the compilation directory.
- The header closure comes from the previous depfile, but it is never trusted
  for a reuse: before restoring, the compiler recomputes the real closure
  (`-M`, with the same flags, system headers included) and the identity must
  match it exactly. The approximate index only decides whether a scan is
  worth running. A stale depfile, a shadowing header or a changed system
  header can therefore never authorize a wrong object. The depfile stored with
  an entry is the compile's own (`-MMD`), so a restored build keeps the fast
  incremental no-op path.
- Entries are written to a private temporary directory and published with one
  directory rename: a concurrent reader sees a complete entry or nothing.
  Metadata is a plain key/value format parsed as data, never executed as Lua.
- Artifact integrity: size and the 32-bit rolling hash on every read;
  `--objcache-verify=sha256` adds full SHA-256 verification of the object and
  of every input digest. `luamake cache verify` checks stored digests.
  Integrity is not authenticity: data and metadata are writable by the same
  user, so a shared cache is trusted input, not a security boundary.
- A rejected entry is never deleted by a reader (a stale reader could delete a
  good entry published meanwhile); `store()` replaces an invalid entry after
  renaming it aside and re-validating it, so a corrupt cache recovers without
  ever losing a good object.
- `--objcache-budget=512M` prunes least-recently-used entries;
  `luamake cache stats|list|verify|clean|prune` inspects and maintains it.
- `--no-objcache` (or no flag) keeps the previous behaviour: the cache is
  opt-in, and a compile is never skipped on an unproven key.

Identity inputs are summarized with a 128-bit rolling digest by default;
`--objcache-verify=sha256` uses SHA-256 for every input as well. The 128-bit
digest is not cryptographic: it resists accidental collisions, not a
deliberate one.

### Portable keys

`--objcache-portable` (or `LUAMAKE_OBJCACHE_PORTABLE=1`) reshapes the identity
so independent checkouts of the same project, under different absolute paths
or users, can share artifacts:

- Paths under the project root become `P/<relative>` in the key (`source=`,
  `dep=`); absolute project paths inside flags (`-I/checkout/inc`) and
  preprocessing environment values are rewritten the same way. The compiler
  runs from the root, so these name the same files in every checkout.
- The compiler is identified by family, resolved name, target triple and
  version instead of its absolute path. A wrapper script keeps its own name
  and never shares artifacts with the compiler it wraps.
- With `-g`, `-ffile-prefix-map=<root>=.` is passed to the compiler (probed
  once per toolchain) so DWARF `comp_dir` and `__FILE__` do not embed the
  checkout path; the working directory then leaves the key. Without prefix
  map support the debug key keeps the working directory, as before.
- System and home paths stay absolute: two machines with different system
  headers must not share an object. Prefix normalization only removes path
  spelling; every content digest is still part of the exact identity, and the
  compiler closure is still recomputed before any reuse.

The default key is unchanged (conservative); portable mode is opt-in and its
equivalence assumption is documented: two toolchains that report the same
family, name, target and version are assumed to compile identically.

### Remote cache (optional)

`--remote-cache=URL` (or `LUAMAKE_REMOTE_CACHE`) shares the same entries
between installations. The URL is either an `http(s)://` endpoint or a plain
directory (a mounted share, `file:///path`). It never replaces the local
cache: the local cache is always consulted first and the remote is only a
second source.

- Entries are stored as one immutable envelope per action identity, with an
  index per approximate key. On a cold checkout the index is what makes a
  remote lookup possible without a local entry.
- Every downloaded envelope is validated before it enters the local cache:
  the identity must match the request, and the declared size, rolling hash
  and SHA-256 digest of the object (and the depfile hashes) must match the
  metadata. A corrupt or misplaced object is rejected, never compiled.
- Integrity is not authenticity: the digest proves the bytes are the ones
  the metadata describes, not who wrote them. A remote cache is trusted as
  far as its server is; without a shared secret nothing is signed.
- **Origin authentication** (opt-in): `--remote-cache-secret=SECRET`,
  `--remote-cache-secret-file=FILE` or `LUAMAKE_REMOTE_CACHE_SECRET` makes
  every envelope and every index line carry an HMAC-SHA256 tag over its
  identity, lengths and payload. With a secret configured, unsigned legacy
  envelopes, forged tags and untagged index lines are rejected and counted
  as authentication failures; without it, entries are only integrity-checked.
  The model is a symmetric shared secret: it authenticates the origin to
  holders of the secret (so the secret must be distributed only to trusted
  writers and readers) and it is not repudiable. Use the secret-file form to
  keep it out of the process list and shell history.
- Failures are counted, never fatal: an unreachable remote is a miss and the
  build continues locally. `--remote-cache-timeout=N` bounds each transfer
  (default 5 s), `--remote-cache-offline` configures it without contacting
  it, `--remote-cache-readonly` never publishes.
- HTTP transfers go through `curl` (GET to fetch, PUT to publish); the
  directory transport publishes with an atomic rename. `--objcache-stats`
  reports gets, hits, puts, errors, authentication failures, bytes and
  transfer seconds.
- A concurrent index update can lose a marker (a future miss, never a wrong
  hit: identities are content hashes and every fetched entry is revalidated).
- Directory remotes can be maintained: `luamake cache remote-stats
  --remote-cache=DIR` prints objects, bytes and age; `luamake cache
  remote-gc --remote-cache=DIR --remote-cache-max-age=DAYS
  --remote-cache-budget=SIZE` removes expired objects and then the oldest
  ones until the size fits the budget. HTTP remotes have no delete
  operation, so maintenance is defined for directory remotes only.

## Packages

```lua
add_requires("foo >=1.0", "bar")
add_repositories("file:///srv/repo", "https://example.com/packages")
```

- Resolution uses semver constraints (`^`, `~`, `>=`, `<`, `=`, `x`, `||`),
  follows transitive manifest deps and detects version conflicts.
- Installed into `.luamake/packages/<name>-<version>/`, cached by content.
- `luamake.lock` records resolved versions, sources and SHA-256 hashes;
  subsequent runs reuse the lock when it satisfies the constraints.
- `--offline` uses only the lock/cache and local repositories.
- Repositories: local directory (`packages/<name>/<version>/`), `file://`,
  or `http(s)://` with an `index.lua` and archives (downloaded with `curl`).
- Archives are hash-verified with the pure-Lua SHA-256 before extraction;
  extraction rejects absolute paths, `..` entries, escaping symlinks,
  hardlinks, devices/fifos and archives that expand beyond the size limit
  (`LUAMAKE_MAX_EXTRACT`, 4 GiB by default).
- Git-sourced packages (`add_urls("https://.../x.git")`) are cloned at the
  version's ref (or the commit pinned by the lockfile) and the resolved commit
  is recorded in `.luamake-meta` and `luamake.lock`; reusing a locked install
  checks out the exact commit.
- A package manifest `luamake.pkg` is a Lua file:
  `{ name, version, deps = {...}, includedirs, linkdirs, links, defines, cflags }`.
- `luamake pkg list|install|remove|update|clean` manages the cache.
- `luamake pkg init [dir] [name] [version]` writes a package skeleton
  (`luamake.pkg`, `src/init.lua`, `README.md`) that the manager accepts as-is;
  it never overwrites an existing manifest. `luamake pkg bump [manifest]
  [major|minor|patch]` rewrites only the version line (comments preserved,
  prerelease dropped). Both work outside a build project.

## Security and trust model

`xmake.lua` is **executable Lua from the project**: it runs with the full
standard library and can execute shell commands. This is not a sandbox and is
not presented as one. The sandbox-like environment exists for namespacing, not
for isolation.

What luamake does verify:

- downloaded archives must match their SHA-256 before extraction, and a
  download is renamed into place only when complete (no truncated archive is
  ever reused);
- archive entries cannot escape the extraction directory, and hardlinks,
  devices and fifos are rejected (only files, directories and checked
  symlinks are extracted);
- the expanded size is capped against decompression bombs;
- git sources resolve to a commit that the metadata and lockfile record;
- the project lock prevents concurrent builds;
- cache writes are atomic and cache files are only consulted from the project's
  own `.luamake` directory; a cached package is reused only when its version,
  configuration and recorded hash/commit match.

What it cannot guarantee:

- a malicious `xmake.lua` has the same power as any Lua script;
- package `on_install` recipes run arbitrary code. They run in a separate
  process with the extracted source as cwd, but **a subprocess is not a
  sandbox**: it has the same user, filesystem and network access as luamake;
- packages you choose to install are trusted after hash verification (the hash
  only proves integrity, not that the package is harmless);
- a shared package cache is trusted: anyone who can write it can influence
  later builds, exactly like a shared compiler cache;
- two repositories offering the same package name are a configuration
  decision (dependency confusion is possible if an untrusted repository is
  ahead of a trusted one); the resolved `source` is recorded in the lockfile;
- `curl`, `tar`, `unzip`, `git` and `xmake` are ordinary system tools and
  trust their own environment.

## Differences from xmake

- Lua-first: no C toolchain package management, no plugins, no remote
  package index format compatibility.
- Parallelism is a dynamic ready queue with critical-path priority, driven by
  the shared process engine (poll-based, POSIX). There is no work-stealing,
  and process cancellation is best effort (see the trust model above).
- No custom task/plugin system, no menus, no precompiled headers, no MSVC.
- The DSL subset is intentionally small; unsupported xmake APIs raise a clear
  "not supported by this pure-Lua build tool" diagnostic instead of silently
  doing nothing. See [xmake-compatibility.md](xmake-compatibility.md).

The tool lives in `luamake/` with tests in `tests/test_luamake.lua` and
`tests/test_native.lua`.
