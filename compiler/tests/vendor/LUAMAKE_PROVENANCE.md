# Vendored LuaMake (test fixture)

`luamake/` is an unmodified snapshot of the LuaMake sources from the main
TermLib repository, used by `compiler/tests/run_luamake_tests.lua` to
validate that a LuaMake compiled by LuaNC behaves like the reference
LuaMake running on PUC Lua.

Provenance:

- Repository: `Leonisaurov/TermLib`
- Commit: `5355ee9a9f3825ad79177089d70b9bcdc921ac8a`
  ("refactor(luamake): one evaluator for data and scripts (G9.7)")
- `luamake` tree hash: `3c1e75e1c6841d27312907218fb389594b4ef154`
- `shared/process.lua` (the only module LuaMake requires from outside
  `luamake/`), blob `37cc5d3f2ca94cfd36e1f5244533eaebf59fc4cf`
- Extracted with:
  `git -C <TermLib checkout> archive 5355ee9 luamake shared/process.lua | tar -x -C compiler/tests/vendor/`

Update it deliberately (and record the new commit here) when the main
LuaMake moves: the test must exercise a known revision, not whatever the
working tree contains, and the main checkout is owned by the TermLib agent
(G9), whose uncommitted work must never leak into this validation.
