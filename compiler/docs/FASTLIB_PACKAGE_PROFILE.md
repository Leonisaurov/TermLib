# Native Dynamic package measurements

These are measurements of one real LuaMake target on Linux x86-64. They are
not a general LuaNC speed claim. `luajit` was not installed in the measured
environment, so the comparison is PUC Lua 5.4.9 versus the packaged LuaNC
interpreter only.

## Workload and method

The workload was `bin/luamake -F build studio` from a clean source archive of
TermLib at `4fdf5855b848b9ec314e4288873f4edf443e2943`. The PUC executable was
`/tmp/luanc-puc54/lua-5.4.9/src/lua`. The packaged app used the opt-in
interpreter policy and the sealed adjacent `fastlib.so` package. The host was
Linux x86-64 with GCC 14.2.0.

`compiler/tests/bench_fastlib_package.py` uses one project path for both modes
because generated Studio binaries contain path-dependent bytes. It clears only
the generated `build` directory between five randomized cold samples, then
runs five randomized fresh processes against a prebuilt output for the warm
samples. Every PUC/package pair produced the same stdout and Studio digest.
Package creation is excluded from these timings. Each sample starts a new
process; no same-process timing is mixed into the medians.

Command:

```bash
python3 compiler/tests/bench_fastlib_package.py \
  --repo "$PWD" \
  --puc /tmp/luanc-puc54/lua-5.4.9/src/lua \
  --package-run /tmp/luanc-studio-instrumented-package/run \
  --samples 5
```

The benchmark's fixed seed was `4293151`. Raw elapsed, user, and system seconds:

| State | Backend | Elapsed samples | Median elapsed | User samples | Median user | System samples | Median system |
|---|---|---|---:|---|---:|---|---:|
| Cold | PUC 5.4.9 | 0.046847, 0.039941, 0.046580, 0.037515, 0.031394 | 0.039941 | 0.026119, 0.024910, 0.027025, 0.023000, 0.018012 | 0.024910 | 0.020722, 0.016692, 0.021147, 0.016109, 0.012213 | 0.016692 |
| Cold | Packaged LuaNC | 0.123718, 0.115004, 0.128476, 0.077123, 0.089017 | 0.115004 | 0.104991, 0.101280, 0.105134, 0.068655, 0.061716 | 0.101280 | 0.022081, 0.014674, 0.023883, 0.008547, 0.027242 | 0.022081 |
| Warm fresh process | PUC 5.4.9 | 0.033854, 0.033037, 0.034645, 0.040331, 0.036370 | 0.034645 | 0.028621, 0.015080, 0.028995, 0.020749, 0.035938 | 0.028621 | 0.007557, 0.021374, 0.009151, 0.022089, 0.005499 | 0.009151 |
| Warm fresh process | Packaged LuaNC | 0.103259, 0.094077, 0.158616, 0.098725, 0.096313 | 0.098725 | 0.074938, 0.080152, 0.076261, 0.086285, 0.079483 | 0.079483 | 0.029527, 0.012225, 0.081926, 0.014347, 0.016265 | 0.016265 |

Both printed `✓ built studio (binary)`. Studio SHA-256 was
`d263a8ef0b0b9cfd123a7f0a57b1efe4d82663b5758aaf0818af0674102418ca`.
The packaged path was slower in this workload.

## One-process phase profile

An opt-in `LUANC_DYNPROFILE` run on the packaged Studio workload measured:

```text
wall=0.115 user=0.085 sys=0.028
dyn phase=package_snapshot us=38867 key=fastlib sealed=1
dyn phase=package_manifest us=75 key=fastlib verified=1
dyn phase=package_verify_total us=39129 key=fastlib ok=1
dyn phase=package_dlopen us=2145 key=fastlib ok=1
dyn phase=load_ir us=50292 key=chunk ok=1
dyn phase=ir_exec us=385 key=closure ok=1
dyn phase=load_ir us=552 key=chunk ok=1
dyn phase=ir_exec us=9 key=closure ok=1
dyn phase=load_ir us=14344 key=chunk ok=1
```

The frontend's nested phase records totalled about 9.4 ms in DCE, 4.9 ms in
parse, 2.6 ms in LNCIR serialization, and less than 2 ms each in the other
reported phases. These nested times are subsets of `load_ir`, not additional
wall time. The 4,583,200-byte `fastlib.so` was hashed and copied into the sealed
memfd in one pass. Manifest checks and parsing were negligible; the snapshot
and initial frontend load were the largest measured costs. The profile shows
one manifest verification and one `dlopen` reused across three chunk loads in
the same app process.

No optimization was made to skip hashing, copying, or sealing: those checks
protect the immutable package snapshot. The measurements did not establish a
safe change that materially reduces that cost. The package remains a companion
DSO and requires `/proc/self/fd` plus sealed Linux memfd support.
