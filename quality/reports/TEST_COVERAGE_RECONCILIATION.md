# Unit-test inventory reconciliation (100 → 98)

Question: the Q11 integrated product reported 100 compiler unit tests; the
standalone `007d5f4` candidate reports 98. Was semantic coverage removed?

## Evidence

- `git ls-tree` / `H.test` static inventory of `compiler/tests/test_*.lua`:
  - `9ba5959` (G12.6 checkpoint): **98** `H.test` registrations in 12 files.
  - `0fec9bd` (G12.6 docs tip): **98** in the same 12 files.
  - `007d5f4` (G13 candidate): **98** in the same 12 files.
  - `eb797c0` (Q11 integrated product): **100** = 98 + **2 integration-only
    tests** added in `compiler/tests/test_project.lua` (`78933ed`/integration
    patch): “one file under two require names is one module” and “one chunk
    name with different source is ambiguous”.
- `git diff --name-status 9ba5959..007d5f4 -- compiler/tests/test_*.lua`:
  only `compiler/tests/test_optimizer.lua` changed. No `test_*.lua` file was
  deleted, renamed or skipped; no `H.skip`/`H.pending` markers exist in the
  standalone tree.
- `compiler/tests/test_optimizer.lua`: same 10 tests. In
  `dce: removes pure dead temporaries, keeps named locals`, the assertion
  changed from checking `removed_instructions > 0` on a source whose only
  removed values were named local stores (now correctly kept because debug
  locals are observable) to a folded-expression case
  (`local y = 1 + 2`) that proves dead folded temporaries are removed while
  named locals remain. This is a correction of the test oracle, not removal
  of coverage; the adjacent assertions still count named-local stores and
  `CLOSURE`.
- `compiler/tests/dynamic/host.lua`, `dynamic/memory.lua`,
  `run_dynamic_tests.lua`, `run_dynamic_cache_tests.lua` were updated for the
  new direct-backend behavior (raw main-function metadata, binary chunks,
  in-process corrupt-cache rebuild, warmed-compiler memory measurement,
  fastlib cache home/invocation counts). Dynamic test count remains 5/5 and
  cache test count 17/17; the new assertions cover L-026 and JIT blob paths
  not present before.
- `quality/compiler/test_inventory.lua` independently scans the materialized
  candidate tree (runner discovery `test_*.lua`) and asserts **98**
  registrations and **0** skip/pending markers in the Q12 core run; artifact
  `test-inventory.json` stores every test name/file.

## Conclusion

The 100 vs 98 difference is fully explained by two integration-only project
alias tests absent from the standalone compiler branch. The standalone
`007d5f4` tree did not lose unit-test semantic coverage relative to its own
previous checkpoint `9ba5959`/`0fec9bd`; the optimizer assertion was corrected
and dynamic/cache tests gained coverage for the direct backend and binary
chunks. The lab adds independent probes (`direct_backend.lua`,
`l026_probe.lua`, `fuzz_binary.lua`, `resource_probe.lua`) where the candidate
suite does not cover a security/reproducibility aspect.
