-- Small calibration set for the external corpus harness, run in CI before a
-- full campaign. It mixes projects known to build with the reference Xmake
-- (pinned from the generation-5 corpus, docs/external-projects.md) with
-- controlled negative cases: a repository that does not exist and a commit
-- that does not exist in a real repository. Both negatives must be reported
-- as missing, never silently built at HEAD.
--
-- Expected in a healthy environment: 4 attempted, 2 Xmake-buildable,
-- 2 missing. REQUIRE_BUILDS=2 turns "nothing really built" into a red job.
return {
  { name = "cal-sv", repo = "https://github.com/uael/sv",
    commit = "b0c92e1be2badd67b2eb3c3baebed43b6f1962ce" },
  { name = "cal-fileSys", repo = "https://github.com/zmz1998/fileSys",
    commit = "1d119ac58be54e0f88a5428089b9bf013e5a8b8c" },
  { name = "cal-missing-repo", repo = "https://github.com/Leonisaurov/termlib-does-not-exist",
    commit = "" },
  { name = "cal-missing-commit", repo = "https://github.com/uael/sv",
    commit = "0000000000000000000000000000000000000000" },
}
