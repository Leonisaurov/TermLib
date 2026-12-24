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
      theme = 2, active = 1, backend = "luanc",
      files = { "/tmp/a.lua", "/tmp/b.lua" },
      cursors = { ["/tmp/a.lua"] = { 3, 4 } },
      folds = { ["/tmp/a.lua"] = { [5] = 9, [12] = 14 } },
      bookmarks = { ["/tmp/a.lua"] = { 2, 7 } },
    }, path)
    local loaded = settings.load(path)
    t.eq(loaded.theme, 2)
    t.eq(loaded.active, 1)
    t.eq(loaded.backend, "luanc")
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
    t.eq(type(loaded.layout), "table", "layout defaults to an empty table")
    t.eq(type(loaded.keys), "table", "keys defaults to an empty table")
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

  t.it("round-trips keybindings and the panel layout", function()
    local path = temp()
    settings.save({
      keys = { build = { "f5" }, save = { "ctrl+s", "f2" } },
      layout = { main = 0.33, right = 0.6 },
    }, path)
    local loaded = settings.load(path)
    t.eq(loaded.keys.build[1], "f5")
    t.eq(#loaded.keys.save, 2)
    t.eq(loaded.layout.main, 0.33)
    t.eq(loaded.layout.right, 0.6)
    os.remove(path)
  end)

  t.it("rejects malformed keybindings and clamps the layout", function()
    local path = temp()
    local file = assert(io.open(path, "wb"))
    file:write([[return {
      keys = { build = 1, run = { "F4", "not a chord!" }, save = "Ctrl+S" },
      layout = { main = 5, right = -1 },
    }]])
    file:close()
    local loaded = settings.load(path)
    t.eq(loaded.keys.build, nil)
    t.eq(loaded.keys.run[1], "f4")
    t.eq(#loaded.keys.run, 1)
    t.eq(loaded.keys.save[1], "ctrl+s")
    t.eq(loaded.layout.main, 0.9)
    t.eq(loaded.layout.right, 0.1)
    os.remove(path)
  end)
end)

t.describe("studio backend", function()
  local backend = require("studio.backend")
  -- The fixture helpers (mkdir_p, write_file, remove_all) live in the build
  -- tooling's util, not in the runtime's minimal termlib.util.
  local util = require("luamake.util")
  local ROOT = t.root or "."
  local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())
  local function fixture(name)
    local dir = util.join(ROOT, "build/tests/studio-backend/run-" .. RUN_ID, name)
    util.remove_all(dir, ROOT)
    return dir
  end
  local function env_compiler()
    local env = os.getenv("LUANC")
    return env and env ~= "" and env or nil
  end

  t.it("defaults to the interpreter and normalizes a saved choice", function()
    t.eq(backend.choice(nil), "lua")
    t.eq(backend.choice("nonsense"), "lua")
    t.eq(backend.choice("luanc"), "luanc")
    t.eq(#backend.flags("lua", "."), 0)
    t.eq(backend.next("lua"), "luanc")
    t.eq(backend.next("luanc"), "lua")
  end)

  t.it("builds the LuaNC flags when a compiler exists", function()
    local root = fixture("with-compiler")
    util.write_file(util.join(root, "bin/luanc"), "#!/bin/sh\n")
    local compiler = env_compiler() or util.join(root, "bin/luanc")
    local flags = backend.flags("luanc", root)
    t.eq(flags[1], "--lua-backend=luanc")
    t.eq(flags[2], "--luanc=" .. compiler)
  end)

  t.it("refuses LuaNC with a message when no compiler exists", function()
    if env_compiler() then return end -- the environment provides one
    local root = fixture("without-compiler")
    util.mkdir_p(root)
    local flags, err = backend.flags("luanc", root)
    t.eq(flags, nil)
    t.ok(err and err:find("LuaNC backend unavailable", 1, true) ~= nil, err)
  end)
end)

t.describe("studio symbols", function()
  local symbols = require("studio.symbols")

  t.it("flattens a document symbol tree with its nesting", function()
    local entries = symbols.flatten({
      { name = "M", kind = 2, range = { start = { line = 0, character = 0 } }, children = {
        { name = "run", kind = 12, range = { start = { line = 4, character = 2 } } },
      } },
      { name = "helper", kind = 12, range = { start = { line = 9, character = 0 } } },
    })
    t.eq(#entries, 3)
    t.eq(entries[1].name, "M")
    t.eq(entries[1].kind, "Module")
    t.eq(entries[1].depth, 0)
    t.eq(entries[2].name, "run")
    t.eq(entries[2].depth, 1)
    t.eq(entries[2].line, 4)
    t.eq(entries[2].character, 2)
    t.eq(entries[3].name, "helper")
  end)

  t.it("accepts flat symbol information and drops incomplete entries", function()
    local entries = symbols.flatten({
      { name = "f", kind = 12, location = { uri = "file:///x.lua",
        range = { start = { line = 3, character = 1 } } } },
      { name = "no range" },
      { kind = 5, range = { start = { line = 1, character = 0 } } },
    })
    t.eq(#entries, 1)
    t.eq(entries[1].name, "f")
    t.eq(entries[1].line, 3)
    t.eq(entries[1].kind, "Function")
  end)

  t.it("labels an entry with indentation, kind and 1-based line", function()
    t.eq(symbols.label({ name = "x", kind = "Field", depth = 1, line = 4 }),
      "  x  (Field, line 5)")
  end)

  t.it("tolerates a nil result", function()
    t.eq(#symbols.flatten(nil), 0)
  end)
end)

t.describe("studio love discovery", function()
  local love = require("studio.love")
  local util = require("luamake.util")
  local ROOT = t.root or "."
  local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())
  local function fixture(name)
    local dir = util.join(ROOT, "build/tests/studio-love/run-" .. RUN_ID, name)
    util.remove_all(dir, ROOT)
    util.mkdir_p(dir)
    return dir
  end

  t.it("recognizes the versioned manifest", function()
    local dir = fixture("manifest")
    util.write_file(util.join(dir, "love.project.lua"), "return { format = 'luanc-love-project' }\n")
    t.eq(love.detect(dir), "love.project.lua")
  end)

  t.it("recognizes the love framework in xmake.lua", function()
    local dir = fixture("framework")
    util.write_file(util.join(dir, "xmake.lua"), 'set_framework("love")\ntarget("game")\n')
    t.eq(love.detect(dir), 'set_framework("love")')
  end)

  t.it("does not guess from a lone main.lua", function()
    local dir = fixture("plain")
    util.write_file(util.join(dir, "main.lua"), 'print("hello")\n')
    util.write_file(util.join(dir, "xmake.lua"), 'target("hello")\n')
    t.eq(love.detect(dir), nil)
    t.eq(love.detect(util.join(dir, "missing")), nil)
  end)

  t.it("creates a native project with the framework and SDK configured", function()
    local dir = fixture("create")
    local files = love.create(dir, { name = "demo", sdk = "compiler/interop" })
    t.contains(table.concat(files, " "), "love.project.lua")
    t.eq(love.detect(dir), "love.project.lua")
    local cfg = love.config(dir)
    t.eq(cfg.engine, "deps/love")
    t.eq(cfg.sdk, "compiler/interop")
    t.eq(love.task(dir, "check"), "love check")
    t.eq(love.task(dir, "build"), "love build")
    t.eq(love.task(dir, "run"), "love run")
    t.eq(love.task(dir, "package"), "love package")
    t.contains(love.describe(dir), "sdk=compiler/interop")
  end)

  t.it("configures framework and SDK while preserving other xmake content", function()
    local dir = fixture("configure")
    util.write_file(util.join(dir, "main.lua"), "return 1\n")
    util.write_file(util.join(dir, "xmake.lua"),
      'target("hello")\n  set_kind("binary")\n')
    love.configure(dir, { game = ".", engine = "deps/love", sdk = "/opt/luanc-sdk" })
    local xmake = util.read_file(util.join(dir, "xmake.lua"))
    t.contains(xmake, 'set_framework("love")')
    t.contains(xmake, 'sdk = "/opt/luanc-sdk"')
    t.contains(xmake, 'target("hello")')
    t.eq(love.config(dir).sdk, "/opt/luanc-sdk")
    -- Reconfiguring replaces the block instead of duplicating it.
    love.configure(dir, { game = ".", engine = "deps/love", sdk = "/moved/sdk" })
    local again = util.read_file(util.join(dir, "xmake.lua"))
    local _, count = again:gsub('set_framework%("love"%)', "")
    t.eq(count, 1)
    t.eq(love.config(dir).sdk, "/moved/sdk")
  end)

  t.it("keeps conventional tasks for non-LOVE projects", function()
    local dir = fixture("conventional")
    util.write_file(util.join(dir, "xmake.lua"), 'target("hello")\n')
    t.eq(love.task(dir, "build"), "build")
    t.eq(love.task(dir, "run"), "run hello")
    t.eq(love.task(dir, "package"), nil)
    t.eq(love.describe(dir), nil)
  end)

  t.it("runs the project's default binary, not a hard-coded target", function()
    local dir = fixture("conventional-app")
    util.write_file(util.join(dir, "xmake.lua"), table.concat({
      'target("mylib")', '  set_kind("bundle")', '  add_files("src/lib.lua")',
      'target("app")', '  set_kind("binary")', '  add_files("main.lua")',
    }, "\n") .. "\n")
    util.write_file(util.join(dir, "main.lua"), 'print("app")\n')
    util.write_file(util.join(dir, "src/lib.lua"), 'return 1\n')
    t.eq(love.task(dir, "run"), "run app")
  end)
end)

t.describe("studio buildstate", function()
  local buildstate = require("studio.buildstate")

  t.it("counts lines without inventing one after a final newline", function()
    t.eq(buildstate.count_lines(""), 0)
    t.eq(buildstate.count_lines("one"), 1)
    t.eq(buildstate.count_lines("one\n"), 1)
    t.eq(buildstate.count_lines("one\ntwo\n"), 2)
    t.eq(buildstate.count_lines("one\ntwo"), 2)
    t.eq(buildstate.count_lines("\n\n"), 2)
  end)

  t.it("describes a running and a cancelling job", function()
    t.eq(buildstate.running_title("build", 4, 12, false),
      " Output - luamake build (running 4s, 12 lines, F8 cancels) ")
    t.contains(buildstate.running_title("build", 4, 12, true), "cancelling...")
    t.eq(buildstate.running_title("build", -3, 0, false),
      " Output - luamake build (running 0s, 0 lines, F8 cancels) ")
  end)

  t.it("reports success and failure distinctly", function()
    local title, footer, status = buildstate.finished("build", 0, false, 3, 7)
    t.eq(status, "ok")
    t.eq(title, " Output - luamake build (exit 0) ")
    t.contains(footer, "luamake build finished with exit code 0 in 3s, 7 lines")
    local _, fail_footer, fail_status = buildstate.finished("build", 2, false, 1, 3)
    t.eq(fail_status, "failed")
    t.contains(fail_footer, "exit code 2")
  end)

  t.it("never reports a cancelled job as a successful build", function()
    local title, footer, status = buildstate.finished("run hello", 0, true, 2, 4)
    t.eq(status, "cancelled")
    t.eq(title, " Output - luamake run hello (cancelled) ")
    t.contains(footer, "luamake run hello cancelled")
    t.not_contains(footer, "finished with exit code")
  end)
end)

t.describe("studio search", function()
  local search = require("studio.search")

  t.it("matches plain text, optionally ignoring case", function()
    t.ok(search.find_in_line("Hello World", "World", false))
    t.eq(search.find_in_line("Hello World", "world", false), nil)
    t.ok(search.find_in_line("Hello World", "world", true))
    t.eq(search.find_in_line("Hello", "", false), nil)
    t.eq(search.find_in_line("Hello", nil, true), nil)
  end)

  t.it("returns line numbers and honours the limit", function()
    local text = "alpha\nbeta\nALPHA two\n"
    local matches = search.match_text(text, "alpha", true)
    t.eq(#matches, 2)
    t.eq(matches[1].line, 1)
    t.eq(matches[2].line, 3)
    local limited = search.match_text(text, "alpha", true, 1)
    t.eq(#limited, 1)
    t.eq(#search.match_text(text, "alpha", true, 0), 0)
  end)

  t.it("summarises with the matches-for phrase and the limit marker", function()
    t.eq(search.summary("needle", 3, false), '3 matches for "needle"')
    t.eq(search.summary("needle", 300, true), '300 matches for "needle" (limit reached)')
  end)
end)

t.describe("studio diagnostics", function()
  local diagnostics = require("studio.diagnostics")

  t.it("merges build and LSP entries in path/line order", function()
    local entries = diagnostics.collect({
      { path = "b.c", line = 9, message = "error: b" },
      { path = "a.lua", line = 2, message = "error: a" },
    }, {
      ["a.lua"] = { { range = { start = { line = 0 } }, severity = 2, message = "unused" } },
    })
    t.eq(#entries, 3)
    t.eq(entries[1].path, "a.lua")
    t.eq(entries[1].line, 1)
    t.eq(entries[1].message, "warning: unused")
    t.eq(entries[2].line, 2)
    t.eq(entries[3].path, "b.c")
  end)

  t.it("steps to the next and previous entry and wraps around", function()
    local entries = {
      { path = "a", line = 1, message = "one" },
      { path = "a", line = 5, message = "two" },
      { path = "b", line = 3, message = "three" },
    }
    t.eq(diagnostics.neighbor(entries, "a", 1, 1).message, "two")
    t.eq(diagnostics.neighbor(entries, "a", 5, -1).message, "one")
    t.eq(diagnostics.neighbor(entries, "b", 3, 1).message, "one")
    t.eq(diagnostics.neighbor(entries, "a", 1, -1).message, "three")
    t.eq(diagnostics.neighbor(entries, "zzz", 1, 1).message, "one")
    t.eq(diagnostics.neighbor(entries, "zzz", 1, -1).message, "three")
    t.eq(diagnostics.neighbor({}, "a", 1, 1), nil)
  end)

  t.it("finds an entry's position and labels it", function()
    local entries = diagnostics.collect({
      { path = "x.c", line = 4, message = "error: missing" },
    }, {})
    t.eq(diagnostics.index_of(entries, entries[1]), 1)
    t.eq(diagnostics.index_of(entries, { path = "x.c", line = 4, message = "other" }), nil)
    t.eq(diagnostics.label(entries[1]), "x.c:4  error: missing")
  end)
end)

t.describe("studio keybindings", function()
  local keys = require("studio.keys")
  t.it("normalizes chords in a fixed modifier order", function()
    t.eq(keys.chord_of({ key = "F12", shift = true }), "shift+f12")
    t.eq(keys.chord_of({ key = "d", ctrl = true, alt = true }), "ctrl+alt+d")
    t.eq(keys.chord_of({ key = "P", ctrl = true }), "ctrl+p")
  end)

  t.it("applies overrides and ignores unknown actions", function()
    local defaults = { build = "f3", save = { "f2", "ctrl+s" }, quit = "ctrl+q" }
    local known = { build = true, save = true, quit = true }
    local map = keys.configure(defaults, { build = { "f5" }, bogus = "f9" }, known)
    t.eq(map.f3, nil, "the replaced default is still bound")
    t.eq(map.f5, "build")
    t.eq(map.f9, nil)
    t.eq(map["ctrl+s"], "save")
    t.eq(keys.action_for(map, { key = "f5" }), "build")
    t.eq(keys.action_for(map, { key = "x" }), nil)
  end)
end)

t.describe("studio drafts", function()
  local drafts = require("studio.drafts")

  t.it("round-trips drafts and reports recovered text", function()
    local path = os.tmpname()
    os.remove(path)
    drafts.save({ ["/p/a.lua"] = "edited" }, path)
    local loaded = drafts.load(path)
    t.eq(loaded["/p/a.lua"], "edited")
    t.eq(drafts.recovered(loaded, "/p/a.lua", "disk"), "edited")
    t.eq(drafts.recovered(loaded, "/p/a.lua", "edited"), nil,
      "an identical draft is not a recovery")
    t.eq(drafts.recovered(loaded, "/p/other.lua", "disk"), nil)
    drafts.save({}, path)
    t.not_ok(io.open(path, "rb"), "the empty store was not removed")
  end)

  t.it("ignores a corrupted or hostile store", function()
    local path = os.tmpname()
    local file = assert(io.open(path, "wb"))
    file:write("return { a = 1, ['/p/b.lua'] = 'ok', ['/p/c.lua'] = {} }")
    file:close()
    local loaded = drafts.load(path)
    t.eq(loaded["/p/b.lua"], "ok")
    t.eq(loaded["/p/c.lua"], nil)
    t.eq(loaded.a, nil)
    os.remove(path)
  end)
end)
