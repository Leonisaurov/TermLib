# Experimental pinned fastlib package mode

Package-required mode is an opt-in build configuration for a generated dynamic
host. The host embeds the SHA-256 digest of one exact manifest and the
build-time identities recorded in that manifest. At runtime the host needs the
package DSO and manifest paths, but does not need `LUANC_BIN`, `LUANC_SRC`, the
compiler source tree, or a C compiler. A missing or mismatched package returns
a load error; package-required mode does not fall back to the private cache or
compile the fastlib.

The current manifest format is `LUANC-FASTLIB-PACKAGE-1`. It binds the artifact
digest and cache key to the dynamic ABI, runtime signature, target, compiler
source identity and digest, LuaNC compiler identity and digest, native compiler
identity, C flags, and fastlib frontend digest. The generated host pins the
manifest digest and those build identities. Runtime parsing is bounded to
16 KiB, requires the exact known field set, and rejects duplicate, unknown,
NUL-containing, or malformed fields.

The host opens the manifest once and hashes and parses the same buffer. It opens
the artifact without following a final symlink, hashes the bytes while copying
them into a sealed Linux memfd, and gives `dlopen` only the `/proc/self/fd`
snapshot. Replacing or modifying the package pathname after validation cannot
change the DSO bytes that are loaded. Package mode fails closed when the
required sealed-memfd support is unavailable.

The packaging interface is still experimental. The executable regression
runner currently performs the build-time identity calculation and emits the
test host:

```sh
PUC=/path/to/lua-5.4.9/src/lua
CC=cc LUA="$PUC" \
LUANC_RUNTIME_DIR="$PWD/compiler/src/luanc/backend/c/runtime" \
  "$PUC" compiler/tests/run_fastlib_package_tests.lua
```

That runner checks clean isolated execution, normal and forced-GC source loads,
no compiler invocation, malformed identity rejection, symlink and manifest
limits, and path replacement at the `dlopen` boundary. It is not yet a general
`dist.lua` packaging option, signing system, or a complete standalone dynamic
compiler distribution workflow.
