# Owner CI failures at candidate `007d5f4` (independent observation)

Recorded from GitHub Actions API after the Q12 final run; these are owner CI
facts, not lab-executed tests. Candidate `feat/lua-native-compiler` was
`007d5f4eba1b0d510a12458a1b365374541eb3b0` at the Q12 pin.

## Workflow `luanc` run `51641267746` — conclusion failure

- `ASan + UBSan differential` job `159624278643`: **failure** (GCC ASan/UBSan
  dynamic test timeouts: `dynamic output ... timeout`, cold/warm timeout,
  corrupt cache no cached module).
- `macOS (clang)` job `159624278914`: **cancelled**.
- Other jobs (cross aarch64, Android Bionic, distribution, native
  differential gcc/clang, diagnostics, unit Lua 5.1-5.5/LuaJIT, TermLib
  apps) succeeded; benchmarks skipped.

## Workflow `matrix` run `51641267765` — conclusion failure

- `Lua 5.5` job `159624278192`: **failure**. Lab evidence in log:
  `luamake soak: 30.0 s ... FAIL interrupted build leaves nothing behind`
  with `orphan processes: 18586`.
- Other matrix jobs succeeded (ARM64 Android Bionic, real terminals, Studio
  PTY, Lua 5.4/5.1/5.3/5.2/LuaJIT, ARM64 Linux glibc).

These runs are why the candidate was recorded as **not a fully green owner
CI checkpoint** at `007d5f4`. The branch later advanced to `a067f4f`
(post-run; not evaluated under Q12).
