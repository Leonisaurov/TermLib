-- Tests for the LuaNC backend selection (luamake/luanc.lua).
--
-- No real LuaNC is required: a fake `luanc` executable records the argv it
-- receives, so the test checks the exact token structure (a path with spaces
-- stays one token, subcommands are separate, no shell string is built by
-- hand) and that the backend is never selected implicitly.
local t = require("harness")
local util = require("luamake.util")
local Project = require("luamake.project")
local luanc = require("luamake.luanc")

local ROOT = t.root or "."
local REPO = util.absolute(ROOT ~= "" and ROOT or ".")
local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())
local FIXTURES = util.join(ROOT, "build/tests/luanc-backend", "run-" .. RUN_ID)

local function fixture(name)
  return util.join(FIXTURES, name)
end

local function write(root, rel, content)
  util.write_file(util.join(root, rel), content)
end

--- A fake compiler: --version answers, `run ...` appends its argv to $ARGV_FILE.
local function fake_luanc(root)
  util.mkdir_p(root)
  local path = util.join(root, "luanc")
  write(root, "luanc", [[
#!/bin/sh
if [ "$1" = "--version" ]; then echo "luanc 9.9.9-test"; exit 0; fi
if [ -n "$ARGV_FILE" ]; then
  : > "$ARGV_FILE"
  for a in "$@"; do printf '%s\n' "$a" >> "$ARGV_FILE"; done
fi
exit 0
]])
  util.chmod_x(path)
  return path
end

t.describe("luanc backend", function()
  t.it("parses the version line", function()
    t.eq(luanc.parse_version("luanc 0.1.0-alpha.1"), "0.1.0-alpha.1")
    t.eq(luanc.parse_version("something else"), "something else")
    t.eq(luanc.parse_version(""), "unknown")
  end)

  t.it("detects an explicit compiler and keeps a path-free identity", function()
    local root = fixture("detect")
    util.remove_all(root, ROOT)
    local fake = fake_luanc(root)
    local ctx = luanc.detect({ luanc = fake })
    t.eq(ctx.path, fake)
    t.eq(ctx.version, "9.9.9-test")
    t.eq(luanc.identity(ctx), "luanc/9.9.9-test")
    t.not_ok(luanc.identity(ctx):find(util.dirname(fake), 1, true),
      "the identity must not contain the install path")
  end)

  t.it("reports a missing compiler with an actionable message", function()
    t.error_matches(function()
      luanc.detect({ luanc = fixture("detect/does-not-exist") })
    end, "LuaNC not found")
  end)

  t.it("builds a structured argv, every value its own token", function()
    local ctx = { path = "/opt/my luanc/bin/luanc", version = "9.9.9-test" }
    local argv = luanc.argv_run(ctx, "my app.lua", { "an arg", "--flag" }, {
      aot = "dynamic", optimize = "2", root = "src dir",
    })
    t.eq(table.concat(argv, "\0"), table.concat({
      "/opt/my luanc/bin/luanc", "run", "--aot=dynamic", "-O2",
      "--root", "src dir", "my app.lua", "an arg", "--flag",
    }, "\0"))
    t.eq(argv[1], "/opt/my luanc/bin/luanc", "the compiler is the program, not the file")
    t.eq(argv[2], "run", "the subcommand is a separate token")
    t.error_matches(function()
      luanc.argv_run(ctx, "a.lua", {}, { optimize = "fast" })
    end, "optimization level")
  end)

  t.it("quotes every token when rendering the command", function()
    local cmd = luanc.command({ "luanc", "run", "a b.lua", "x'y" })
    t.eq(cmd, "'luanc' 'run' 'a b.lua' 'x'\\''y'")
  end)

  t.it("never selects LuaNC implicitly", function()
    t.eq(luanc.backend_for({}, {}), "lua")
    t.eq(luanc.backend_for({ lua_backend = "luanc" }, { lua_backend = "lua" }), "luanc",
      "the target override wins")
    t.not_ok(luanc.enabled("lua"), "lua is not luanc")
    t.not_ok(luanc.enabled("luajit"), "luajit is not luanc")
  end)

  t.it("runs a Lua target through the structured luanc argv", function()
    local root = fixture("project")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
target("app")
    set_kind("binary")
    add_files("main.lua")
    set_runargs("first arg", "second")
]])
    write(root, "main.lua", "print('app')\n")
    require("luamake.glob").invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    require("luamake.build").build(project, { project:get("app") }, {})
    local fake = fake_luanc(util.absolute(fixture("project-bin")))
    local record = util.absolute(fixture("argv.txt"))
    os.remove(record)
    local ok = util.exec("cd " .. util.shell_quote(root) .. " && ARGV_FILE=" .. util.shell_quote(record)
      .. " " .. util.shell_quote(util.interpreter()) .. " "
      .. util.shell_quote(REPO .. "/bin/luamake") .. " -P . --lua-backend=luanc --luanc="
      .. util.shell_quote(fake) .. " --luanc-opt=2 run app")
    t.ok(ok, "luamake run with the luanc backend failed")
    local text = util.read_file(record) or ""
    local lines = {}
    for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
    t.eq(lines[1], "run", "first argv token is the subcommand")
    t.eq(lines[2], "-O2", "optimization level")
    local artifact
    for index, line in ipairs(lines) do
      if line:match("app$") then artifact = index; break end
    end
    t.ok(artifact ~= nil, "built artifact token present: " .. table.concat(lines, "|"))
    t.eq(lines[artifact + 1], "first arg", "run argument with a space stays one token")
    t.eq(lines[artifact + 2], "second")
    local root_seen = false
    for index, line in ipairs(lines) do
      if line == "--root" and lines[index + 1] == util.absolute(root) then root_seen = true end
    end
    t.ok(root_seen, "the project root is passed to LuaNC")
  end)
end)
