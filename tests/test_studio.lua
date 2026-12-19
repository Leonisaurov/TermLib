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

t.describe("studio settings", function()
  local settings = require("studio.settings")

  local function temp()
    local path = os.tmpname()
    os.remove(path)
    return path
  end

  t.it("round-trips a session", function()
    local path = temp()
    settings.save({
      theme = 2, active = 1,
      files = { "/tmp/a.lua", "/tmp/b.lua" },
      cursors = { ["/tmp/a.lua"] = { 3, 4 } },
      folds = { ["/tmp/a.lua"] = { [5] = 9, [12] = 14 } },
      bookmarks = { ["/tmp/a.lua"] = { 2, 7 } },
    }, path)
    local loaded = settings.load(path)
    t.eq(loaded.theme, 2)
    t.eq(loaded.active, 1)
    t.eq(#loaded.files, 2)
    t.eq(loaded.files[2], "/tmp/b.lua")
    t.eq(loaded.cursors["/tmp/a.lua"][1], 3)
    t.eq(loaded.cursors["/tmp/a.lua"][2], 4)
    t.eq(loaded.folds["/tmp/a.lua"][5], 9)
    t.eq(loaded.folds["/tmp/a.lua"][12], 14)
    t.eq(loaded.bookmarks["/tmp/a.lua"][1], 2)
    t.eq(loaded.bookmarks["/tmp/a.lua"][2], 7)
    t.not_ok(io.open(path .. ".tmp", "rb"), "the temporary file was left behind")
    os.remove(path)
  end)

  t.it("starts from defaults on a corrupted file", function()
    local path = temp()
    local file = assert(io.open(path, "wb"))
    file:write("this is { not lua")
    file:close()
    local loaded = settings.load(path)
    t.eq(loaded.theme, 1)
    t.eq(#loaded.files, 0)
    os.remove(path)
  end)

  t.it("drops unknown fields and wrong types", function()
    local path = temp()
    local file = assert(io.open(path, "wb"))
    file:write([[return {
      theme = "dark",
      active = 2.7,
      files = { 1, "ok.lua", {} },
      cursors = { a = { 1 }, b = { "x", 2 }, c = { 5, 6 } },
      injected = "dropped",
    }]])
    file:close()
    local loaded = settings.load(path)
    t.eq(loaded.theme, 1)
    t.eq(loaded.active, 2)
    t.eq(#loaded.files, 1)
    t.eq(loaded.files[1], "ok.lua")
    t.eq(loaded.cursors.a, nil)
    t.eq(loaded.cursors.b, nil)
    t.eq(loaded.cursors.c[2], 6)
    t.eq(loaded.injected, nil)
    os.remove(path)
  end)

  t.it("does not execute code found in the settings file", function()
    local path = temp()
    local marker = temp()
    local file = assert(io.open(path, "wb"))
    file:write("return { theme = os.execute('touch " .. marker .. "') }\n")
    file:close()
    local loaded = settings.load(path)
    t.eq(loaded.theme, 1)
    t.not_ok(io.open(marker, "rb"), "the settings file ran a command")
    os.remove(path)
  end)

  t.it("survives a file that errors when loaded", function()
    local path = temp()
    local file = assert(io.open(path, "wb"))
    file:write("error('boom')\n")
    file:close()
    local loaded = settings.load(path)
    t.eq(loaded.theme, 1)
    os.remove(path)
  end)

  t.it("serializes deterministically", function()
    local a = settings.serialize({ theme = 1, files = { "x" } })
    local b = settings.serialize({ files = { "x" }, theme = 1 })
    t.eq(a, b)
  end)
end)
