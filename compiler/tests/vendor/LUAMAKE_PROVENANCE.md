# Vendored LuaMake (test fixture)

`luamake/`, `shared/`, `bin/luamake`, `tests/luanc_contract.lua` and
`tests/test_evaluator.lua` are unmodified snapshots from the main TermLib
repository, used by the LuaMake tests in this branch (`run_luamake_tests.lua`,
`run_luamake_contract_tests.lua`) to validate that a LuaMake compiled by
LuaNC behaves like the reference LuaMake running on PUC Lua.

Provenance:

- Repository: `Leonisaurov/TermLib`
- Commit: `2f56c1698b2a600d1d30db23587e3399c6d7e8c4`
  ("docs(g9): 30 Xmake-buildable repositories, final distribution and checkpoint", G9-Final)
- `luamake` tree hash: `6b6f736e9050e9e72870f51d5a524eb5bcdea33a`
- `shared` tree hash: `d42b9b2688073f7fcd3fed23481ea099126d910d`
- `bin/luamake` blob: `8b15c2231e617fa13a0fdb31b41a9568f0374a79`
- `tests/luanc_contract.lua` blob: `ffec3bc87989b5deec0db1b379b32f82f0952e50`
- `tests/test_evaluator.lua` blob: `f64746d2b74c23072ee52c3ff4d552085fd974b2`
- Extracted with:
  `git -C <TermLib checkout> archive 2f56c16 luamake shared bin/luamake tests/luanc_contract.lua tests/test_evaluator.lua | tar -x -C compiler/tests/vendor/`

Update it deliberately (and record the new commit here) when the main
LuaMake moves: the tests must exercise a known revision, not whatever the
working tree contains, and the main checkout is owned by the TermLib agent
(G9), whose uncommitted work must never leak into this validation.
