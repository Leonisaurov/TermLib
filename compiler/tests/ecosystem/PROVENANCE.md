# Ecosystem snapshots

Genuine, unmodified TermLib modules copied for compilation tests.  Each
file keeps its original content; do not edit them here - update the
snapshot from the source repository instead.

Source: `Leonisaurov/TermLib` (main checkout), commit `f34e43d`
("feat(luamake): package authoring (pkg init, pkg bump)").

| File | Origin |
| --- | --- |
| `luamake/sha256.lua` | `luamake/sha256.lua` |
| `luamake/semver.lua` | `luamake/semver.lua` |
| `termlib/ansi.lua` | `src/termlib/ansi.lua` |
| `termlib/style.lua` | `src/termlib/style.lua` |
| `termlib/size.lua` | `src/termlib/size.lua` |
| `termlib/json.lua` | `src/termlib/json.lua` |

The drivers in `drivers/` exercise each module and are compared byte for
byte with the reference interpreter; the modules themselves are the real
implementations.
