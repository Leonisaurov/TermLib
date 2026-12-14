-- Studio helpers: Git CLI command building and output parsing (no repository
-- needed; the end-to-end PTY flow lives in tests/studio_e2e.py).
local t = require("harness")
local git = require("studio.git")

t.describe("studio git", function()
  t.it("quotes arguments for the shell", function()
    t.eq(git.quote("a b"), "'a b'")
    t.eq(git.quote("it's"), "'it'\\''s'")
    t.eq(git.command("/tmp/p", "status"), "git -C '/tmp/p' status")
  end)

  t.it("parses porcelain status with a branch", function()
    local status = git.parse_status(table.concat({
      "## main...origin/main [ahead 2, behind 1]",
      " M src/a.lua",
      "?? new file.txt",
      "A  staged.lua",
      "R  old.lua -> renamed.lua",
    }, "\n"))
    t.eq(status.branch, "main")
    t.eq(status.ahead, 2)
    t.eq(status.behind, 1)
    t.eq(#status.entries, 4)
    t.eq(status.entries[1].path, "src/a.lua")
    t.eq(status.entries[1].code, "M")
    t.eq(status.entries[2].code, "??")
    t.eq(status.entries[2].path, "new file.txt")
    t.eq(status.entries[3].code, "A")
    t.eq(status.entries[4].path, "renamed.lua")
  end)

  t.it("handles a repository without commits", function()
    local status = git.parse_status("## No commits yet on main\n?? x.lua")
    t.eq(status.branch, "main")
    t.eq(#status.entries, 1)
  end)

  t.it("navigates unified diff hunks in both directions", function()
    local diff = table.concat({
      "diff --git a/a.lua b/a.lua",
      "--- a/a.lua",
      "+++ b/a.lua",
      "@@ -1,3 +1,4 @@",
      " line",
      "@@ -10,2 +11,2 @@",
      "-old",
      "+new",
    }, "\n")
    t.eq(#git.hunk_lines(diff), 2)
    t.eq(git.next_hunk(diff, 0), 4)
    t.eq(git.next_hunk(diff, 4), 6)
    t.eq(git.next_hunk(diff, 6), 4, "wraps to the first hunk")
    t.eq(git.next_hunk(diff, 6, true), 4)
    t.eq(git.next_hunk(diff, 4, true), 6, "wraps backwards to the last hunk")
    t.eq(git.next_hunk("no hunks", 1), nil)
  end)

  t.it("parses git log --oneline", function()
    local commits = git.parse_log("abc1234 fix: one\ndef5678 feat: two\n")
    t.eq(#commits, 2)
    t.eq(commits[1].hash, "abc1234")
    t.eq(commits[1].subject, "fix: one")
    t.eq(commits[2].subject, "feat: two")
  end)
end)
