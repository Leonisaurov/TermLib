-- Local demo package repository for luamake (never published).
--
-- Layout: packages/<name>/<version>/ with a luamake.pkg manifest (an Xmake-style
-- definition is also accepted). A project opts in with:
--
--   add_repositories("examples/repository")
--   add_requires("acme.color", "acme.solar", "mathx")
--
-- The consumer directory next to this file is a complete working example.
return {
  name = "termlib-demo-repo",
  description = "Authentic local packages used by examples/repository/consumer",
}
