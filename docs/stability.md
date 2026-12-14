# Stability and security policy

This document states what third parties may rely on. It applies to the
0.4.0 distribution candidates of TermLib and luamake; nothing here is a
promise that an unpublished interface will never change, and no repository is
published by this project yet.

## API stability levels

Every public interface is classified as one of:

| Level | Meaning |
| --- | --- |
| **stable** | Documented in `docs/api.md` / `docs/luamake.md`; incompatible changes need a major version. |
| **experimental** | Documented but may change in a minor version; marked as such where it is documented. |
| **deprecated** | Still works, emits no new features, is removed in the next major version. |
| **internal** | Everything under `luamake/` with a leading underscore, private fields of objects, and modules not listed in the rockspec. No compatibility promise. |

Stable today (summary; the full list is in the product manuals):

- TermLib: `termlib` entry points for app, screen, widget, layout, input,
  document, reactive state, plugin registry and command registry that are
  documented in `docs/api.md`.
- luamake: the `xmake.lua` DSL subset listed in `docs/xmake-compatibility.md`,
  the CLI tasks and options in `docs/distribution.md`, the object-cache
  command group, and extension manifests in `docs/extensions.md`.

The `xmake.lua` DSL is compatible *progressively* with Xmake: a construct
outside the implemented subset fails with a diagnostic instead of being
silently ignored. That is a compatibility promise, not a claim of full Xmake
parity.

## Versioning

- TermLib and luamake are versioned independently.
- A major version may break stable interfaces; a minor version may add
  interfaces and change experimental ones; a patch version only fixes.
- Extension manifests state the product version they require
  (`termlib>=0.4`, `luamake^0.4`); the registry checks it before loading.

## Security policy

### Trust model

- A shared object cache (local or remote) is **untrusted input**. Content
  integrity (SHA-256) is not authenticity: a writer that can rewrite both
  data and metadata can forge an entry. The cache never executes metadata;
  it parses a plain key/value format.
- A package repository is untrusted input. Package recipes run as the
  invoking user; a subprocess is not a security boundary.
- Archive extraction is bounded and rejects unsafe paths, but a package
  script can do anything the user can do. Install only from sources you
  trust.

### Included hardening

- Object cache: exact action identity, compiler-recomputed header closure
  before reuse, atomic publication, corrupt-entry recovery without deleting
  good entries, optional SHA-256 verification.
- Packages: SHA-256 of every archive, safe tar extraction (no absolute or
  parent paths, no escaping links), lockfiles, offline mode.
- The build engine never evaluates metadata as Lua code.

### Reporting

This project has no public security contact yet (nothing is published).
Until one exists, report issues privately to the repository owner; do not
open a public issue for a vulnerability. A response time commitment will be
published with the first public release.

## What is not promised

- Bit-identical artifacts across different compilers or platforms.
- Reuse of object-cache entries across machines with different system
  headers (paths outside the project root stay absolute).
- Compatibility with terminal emulators or screen readers that have not
  been validated; see `docs/compatibility.md`.
- Portability beyond the platforms tested in `docs/portability.md`.
