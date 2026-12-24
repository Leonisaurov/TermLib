-- Tests for the LOVE Native contract: discovery, manifest, engine/SDK
-- validation, ABI identity, the module graph, the plan and the lifecycle
-- orchestration with a stub SDK.  Nothing here builds a real engine or opens
-- a window; the real-engine walkthrough is CI (tests/love_lifecycle.sh).
local t = require("harness")
local util = require("luamake.util")
local love = require("luamake.love")
local Project = require("luamake.project")

local ROOT = t.root or "."
local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())

local function fixture(name)
  return util.join(ROOT, "build/tests/love/run-" .. RUN_ID, name)
end

t.describe("love native contract", function()
  local function project_dir(name, files)
    local dir = fixture(name)
    util.remove_all(dir, ROOT)
    for rel, content in pairs(files) do
      util.write_file(util.join(dir, rel), content)
    end
    return dir
  end

  local function engine(dir, opts)
    opts = opts or {}
    util.write_file(util.join(dir, "deps/love/src/love.cpp"), "-- engine\n")
    util.write_file(util.join(dir, "deps/love/src/common/version.h"),
      '#define LOVE_VERSION_STRING "11.5"\n')
    util.write_file(util.join(dir, "deps/love/CMakeLists.txt"),
      opts.unpatched and "project(love)\n"
        or "project(love)\n# LUANC_SDK_DIR option\n")
    return util.join(dir, "deps/love")
  end

  -- A stub installed-SDK prefix: the real tools are CI's job; the contract
  -- checks and orchestration are what run here.
  local function sdk(dir, opts)
    opts = opts or {}
    local abi = opts.abi or "luanc-dynamic-6"
    local runtime_abi = opts.runtime_abi or abi
    local root = util.join(dir, "sdk")
    util.write_file(util.join(root, "tools/love_aot.lua"), [[
local out
for i = 1, #arg do
  if arg[i] == "--out" then out = arg[i + 1] end
end
assert(out, "stub: --out")
local f = assert(io.open(out, "wb"))
f:write("/* stub registry */\n")
f:close()
io.write("love-native stub-project love=11.5 commit=none optimize=1 abi=luanc-dynamic-6 runtime=stub compiler=test\n")
]])
    util.write_file(util.join(root, "tools/love_native_cli.lua"), "-- cli\n")
    util.write_file(util.join(root, "tools/install_sdk.sh"), "#!/bin/sh\n")
    util.write_file(util.join(root, "love/love_native_build.sh"), [[
#!/usr/bin/env bash
set -euo pipefail
build=$2
mkdir -p "$build/bin"
cat > "$build/bin/love" <<'STUB'
]] .. t.shell_shebang() .. "\n" .. [[exit 0
STUB
chmod +x "$build/bin/love"
echo "executable: $build/bin/love"
]])
    util.write_file(util.join(root, "love/package_love_native.sh"), [[
#!/usr/bin/env bash
set -euo pipefail
out=$4
mkdir -p "$out/game"
echo packaged > "$out/README"
echo game > "$out/game/data.txt"
]])
    util.write_file(util.join(root, "runtime/luanc_rt.h"), "/* runtime */\n")
    util.write_file(util.join(root, "runtime/luanc_rt.c"),
      '#define LNC_DYNABI "' .. runtime_abi .. '"\n')
    util.write_file(util.join(root, "share/luanc/src/luanc/backend/c/emit.lua"),
      'local M = {}\nM.DYNABI = "' .. abi .. '"\nreturn M\n')
    util.write_file(util.join(root, "include/luanc/lnc.h"),
      '#define LNC_SDK_VERSION "0.1.0"\n#define LNC_ABI_VERSION 1\n')
    util.write_file(util.join(root, "src/lnc_api.c"), "/* sdk */\n")
    util.write_file(util.join(root, "src/lnc_aux.c"), "/* aux */\n")
    util.write_file(util.join(root, "VERSION"), "sdk 0.1.0\nabi 1\n")
    return root
  end

  t.it("requires main.lua", function()
    local dir = project_dir("not-a-game", { ["readme.txt"] = "x\n" })
    t.error_matches(function() love.discover(dir) end,
      "is not a LÖVE project %(main%.lua not found%)")
  end)

  t.it("validates the manifest format and version", function()
    local dir = project_dir("bad-manifest", {
      ["main.lua"] = "print(1)\n",
      ["love.project.lua"] = 'return { format = "nope", version = 1 }\n',
    })
    t.error_matches(function() love.load_manifest(dir) end, "expected format")
    util.write_file(util.join(dir, "love.project.lua"),
      'return { format = "luanc-love-project", version = 2 }\n')
    t.error_matches(function() love.load_manifest(dir) end, "unsupported manifest version")
  end)

  t.it("names a missing engine and a missing SDK", function()
    local dir = project_dir("missing-engine", { ["main.lua"] = "print(1)\n" })
    t.error_matches(function() love.engine_source(util.join(dir, "deps/love")) end,
      "engine source not found at")
    engine(dir)
    t.error_matches(function() love.sdk_root(util.join(dir, "sdk")) end,
      "LuaNC Native SDK not found at")
  end)

  t.it("checks a pinned engine commit in a git checkout", function()
    if not util.exec("command -v git >/dev/null 2>&1") then
      t.skip("git is not installed")
    end
    local dir = project_dir("engine-pin", { ["main.lua"] = "print(1)\n" })
    local src = engine(dir)
    t.ok(util.exec("git init -q " .. util.shell_quote(src)), "engine repo")
    util.exec("git -C " .. util.shell_quote(src) .. " add -A")
    util.exec("git -C " .. util.shell_quote(src)
      .. " -c user.email=t@t -c user.name=t commit -q -m engine")
    local head = util.trim(util.exec_capture("git -C " .. util.shell_quote(src) .. " rev-parse HEAD"))
    t.ok(love.engine_source(src, { engine = { love_commit = head:sub(1, 8) } }), "matching pin")
    t.error_matches(function()
      love.engine_source(src, { engine = { love_commit = "0000000000000000000000000000000000000000" } })
    end, "the manifest pins")
  end)

  t.it("builds the module graph and accepts engine modules", function()
    local dir = project_dir("graph", {
      ["main.lua"] = 'local f = require("lib.foo")\nrequire("love.graphics")\nrequire("table")\n',
      ["lib/foo.lua"] = "return 1\n",
    })
    local graph = love.module_graph(dir, { modules = { "main.lua", "lib/foo.lua" } })
    t.eq(#graph.modules, 2)
    t.eq(#graph.edges, 1)
    t.eq(graph.edges[1].from, "main.lua")
    t.eq(graph.edges[1].to, "lib/foo.lua")
  end)

  t.it("rejects an uncompiled require and a missing require", function()
    local dir = project_dir("graph-errors", {
      ["main.lua"] = 'require("lib.bar")\nrequire("nope")\n',
      ["lib/bar.lua"] = "return 1\n",
    })
    t.error_matches(function()
      love.module_graph(dir, { modules = { "main.lua" } })
    end, "lib/bar%.lua is not compiled")
    t.error_matches(function()
      love.module_graph(dir, { modules = { "main.lua", "lib/bar.lua" } })
    end, "require%(\"nope\"%): not found")
  end)

  t.it("rejects a manifest module that does not exist", function()
    local dir = project_dir("manifest-module", { ["main.lua"] = "print(1)\n" })
    t.error_matches(function()
      love.module_graph(dir, { modules = { "gone.lua" } })
    end, "manifest module gone%.lua not found")
  end)

  t.it("follows love.filesystem.load of a file and rejects a missing one", function()
    local dir = project_dir("load-edge", {
      ["main.lua"] = 'love.filesystem.load("data/mod.lua")\n',
      ["data/mod.lua"] = "return 1\n",
    })
    local graph = love.module_graph(dir, { modules = { "main.lua" } })
    t.eq(#graph.edges, 1)
    t.eq(graph.edges[1].to, "data/mod.lua")
    util.remove_all(util.join(dir, "data"), dir)
    t.error_matches(function()
      love.module_graph(dir, { modules = { "main.lua" } })
    end, "love%.filesystem%.load%(\"data/mod%.lua\"%): not found")
  end)

  t.it("plans the contract targets and reports ABI/runtime identity", function()
    local dir = project_dir("plan", {
      ["game/main.lua"] = "print(1)\n",
      ["game/love.project.lua"] = table.concat({
        'return { format = "luanc-love-project", version = 1, name = "g",',
        '  entry = "main.lua", modules = { "main.lua" }, assets = {},',
        '  engine = { love = "11.5", snippets = "auto" },',
        '  runtime = { mode = "strict" }, target = { os = "linux", arch = "x86_64" },',
        '  optimize = 1 }',
      }, "\n") .. "\n",
    })
    local engine_dir = engine(dir)
    local sdk_dir = sdk(dir)
    local plan = love.plan({ game = util.join(dir, "game"), engine = engine_dir, sdk = sdk_dir })
    t.eq(plan.framework, "love")
    t.eq(plan.experimental, true)
    t.eq(#plan.modules, 1)
    t.eq(#plan.targets, 5)
    t.eq(plan.targets[1], "love_engine")
    t.eq(plan.targets[5], "love_package")
    t.eq(plan.aot, util.absolute(util.join(sdk_dir, "tools/love_aot.lua")))
    t.eq(plan.manifest.name, "g")
    t.eq(plan.abi, "luanc-dynamic-6")
    t.eq(plan.runtime_abi, "luanc-dynamic-6")
    t.eq(plan.sdk_info.layout, "prefix")
    t.eq(#plan.tools, #love.TOOLS)
  end)

  t.it("reports precise diagnostics for missing files, patched engine, ABI and target", function()
    local dir = project_dir("diagnostics", {
      ["game/main.lua"] = "print(1)\n",
      ["game/love.project.lua"] = table.concat({
        'return { format = "luanc-love-project", version = 1, name = "g",',
        '  entry = "main.lua", modules = { "main.lua" }, assets = { "assets/missing.png" },',
        '  engine = { love = "11.5", snippets = "auto" },',
        '  runtime = { mode = "strict" }, target = { os = "linux", arch = "x86_64" },',
        '  optimize = 1 }',
      }, "\n") .. "\n",
    })
    local engine_dir = engine(dir, { unpatched = true })
    local sdk_dir = sdk(dir, { abi = "luanc-dynamic-4" })
    local plan = love.plan({ game = util.join(dir, "game"), engine = engine_dir, sdk = sdk_dir })
    local ok, err = pcall(love.check, plan, { require_toolchain = false })
    t.not_ok(ok)
    t.contains(tostring(err), "does not carry the LuaNC patch set")
    t.contains(tostring(err), "unsupported LuaNC runtime ABI")
    t.contains(tostring(err), "manifest asset assets/missing.png not found")

    -- A target that differs from the host is rejected before a doomed build.
    local host = love.host_os()
    local other = host == "linux" and "windows" or "linux"
    util.write_file(util.join(dir, "game/love.project.lua"), table.concat({
      'return { format = "luanc-love-project", version = 1, name = "g",',
      '  entry = "main.lua", modules = { "main.lua" }, assets = {},',
      '  engine = { love = "11.5", snippets = "auto" },',
      '  runtime = { mode = "strict" }, target = { os = "' .. other .. '", arch = "x86_64" },',
      '  optimize = 1 }',
    }, "\n") .. "\n")
    local plan2 = love.plan({ game = util.join(dir, "game"),
      engine = engine(dir), sdk = sdk(dir) })
    local ok2, err2 = pcall(love.check, plan2, { require_toolchain = false })
    t.not_ok(ok2)
    t.contains(tostring(err2), "differs from host os")
  end)

  t.it("set_framework accepts love only", function()
    local dir = project_dir("framework", {
      ["xmake.lua"] = 'set_framework("love")\nlove_project { game = ".", engine = "deps/love" }\n',
    })
    local project = Project.new(dir, "xmake.lua"):load()
    t.eq(project.framework, "love")
    t.eq(project.love.game, ".")
    t.eq(project.love.engine, "deps/love")
    util.write_file(util.join(dir, "xmake.lua"), 'set_framework("other")\n')
    t.error_matches(function() Project.new(dir, "xmake.lua"):load() end, "unknown framework: other")
  end)
end)

t.describe("love native backend", function()
  local function fixture2(name)
    return util.join(ROOT, "build/tests/love/backend-" .. RUN_ID, name)
  end

  local function project_dir(name, files)
    local dir = fixture2(name)
    util.remove_all(dir, ROOT)
    for rel, content in pairs(files or {}) do
      util.write_file(util.join(dir, rel), content)
    end
    return dir
  end

  -- Reuse the same stub table via a local copy of the contract fixtures.
  local function engine(dir, opts)
    opts = opts or {}
    util.write_file(util.join(dir, "engine/src/love.cpp"), "-- engine\n")
    util.write_file(util.join(dir, "engine/src/common/version.h"),
      '#define LOVE_VERSION_STRING "11.5"\n')
    util.write_file(util.join(dir, "engine/CMakeLists.txt"),
      opts.unpatched and "project(love)\n" or "project(love)\n# LUANC_SDK_DIR\n")
    util.write_file(util.join(dir, "engine/license.txt"), "zlib\n")
    return util.join(dir, "engine")
  end

  local function stub_sdk(dir)
    local root = util.join(dir, "sdk")
    util.write_file(util.join(root, "tools/love_aot.lua"), [[
local out
for i = 1, #arg do
  if arg[i] == "--out" then out = arg[i + 1] end
end
assert(out, "stub: --out")
local f = assert(io.open(out, "wb"))
f:write("/* stub registry */\n")
f:close()
io.write("love-native order love=11.5 commit=none optimize=1 abi=luanc-dynamic-6 runtime=stub compiler=test\n")
]])
    util.write_file(util.join(root, "tools/love_native_cli.lua"), "-- cli\n")
    util.write_file(util.join(root, "tools/install_sdk.sh"), "#!/bin/sh\n")
    util.write_file(util.join(root, "love/love_native_build.sh"), [[
#!/usr/bin/env bash
set -euo pipefail
build=$2
mkdir -p "$build/bin"
cat > "$build/bin/love" <<'STUB'
]] .. t.shell_shebang() .. "\n" .. [[exit 0
STUB
chmod +x "$build/bin/love"
echo "executable: $build/bin/love"
]])
    util.write_file(util.join(root, "love/package_love_native.sh"), [[
#!/usr/bin/env bash
set -euo pipefail
out=$4
mkdir -p "$out/game"
echo packaged > "$out/README"
echo game > "$out/game/data.txt"
]])
    util.write_file(util.join(root, "runtime/luanc_rt.h"), "/* runtime */\n")
    util.write_file(util.join(root, "runtime/luanc_rt.c"),
      '#define LNC_DYNABI "luanc-dynamic-6"\n')
    util.write_file(util.join(root, "share/luanc/src/luanc/backend/c/emit.lua"),
      'local M = {}\nM.DYNABI = "luanc-dynamic-6"\nreturn M\n')
    util.write_file(util.join(root, "include/luanc/lnc.h"),
      '#define LNC_SDK_VERSION "0.1.0"\n#define LNC_ABI_VERSION 1\n')
    util.write_file(util.join(root, "src/lnc_api.c"), "/* sdk */\n")
    util.write_file(util.join(root, "src/lnc_aux.c"), "/* aux */\n")
    util.write_file(util.join(root, "VERSION"), "sdk 0.1.0\nabi 1\n")
    return root
  end

  t.it("init writes a project that check accepts", function()
    local dir = fixture2("starter")
    util.remove_all(dir, ROOT)
    local files = love.init_project(dir, { name = "demo" })
    t.contains(table.concat(files, " "), "xmake.lua")
    t.contains(table.concat(files, " "), "love.project.lua")
    t.error_matches(function()
      love.init_project(dir, { name = "again" })
    end, "is not empty")
    t.error_matches(function()
      love.init_project(fixture2("bad-name"), { name = "no spaces" })
    end, "invalid project name")
    t.contains(util.read_file(util.join(dir, "main.lua")), "demo")
    -- The starter itself validates against a synthetic engine and stub SDK.
    util.write_file(util.join(dir, "deps/love/src/love.cpp"), "-- engine\n")
    util.write_file(util.join(dir, "deps/love/src/common/version.h"),
      '#define LOVE_VERSION_STRING "11.5"\n')
    util.write_file(util.join(dir, "deps/love/CMakeLists.txt"),
      "project(love)\n# LUANC_SDK_DIR\n")
    local plan = love.plan({ game = dir, engine = util.join(dir, "deps/love"),
      sdk = stub_sdk(dir), build_dir = util.join(dir, "build/love") })
    love.check(plan, { require_toolchain = false })
    t.eq(plan.modules[1], "main.lua")
  end)

  t.it("stages assets without Lua sources or excluded roots", function()
    local dir = project_dir("assets", {
      ["game/main.lua"] = "return 1\n",
      ["game/conf.lua"] = "return 2\n",
      ["game/assets/logo.png"] = "png\n",
      ["game/data.txt"] = "data\n",
      ["engine/src/love.cpp"] = "-- engine\n",
      ["engine/src/x.lua"] = "return 3\n",
    })
    local plan = {
      game = { dir = util.join(dir, "game") },
      engine = util.join(dir, "engine"),
      build_dir = util.join(dir, "build"),
    }
    local dest, n = love.stage_assets(plan)
    t.eq(n, 2)
    t.ok(util.exists(util.join(dest, "assets/logo.png")), "nested asset copied")
    t.ok(util.exists(util.join(dest, "data.txt")), "top-level data copied")
    t.not_ok(util.exists(util.join(dest, "main.lua")), "Lua source is not packaged")
    t.not_ok(util.exists(util.join(dest, "assets/x.lua")), "engine tree excluded")
  end)

  t.it("module graph skips the engine and build directories", function()
    local dir = project_dir("graph-exclude", {
      ["main.lua"] = "return 1\n",
      ["engine/src/snippet.lua"] = "return 2\n",
      ["build/love/generated.lua"] = "return 3\n",
    })
    local graph = love.module_graph(dir, nil, {
      util.join(dir, "engine"), util.join(dir, "build"),
    })
    t.eq(#graph.modules, 1)
    t.eq(graph.modules[1], "main.lua")
  end)

  t.it("build, package and run orchestrate the SDK tools", function()
    local dir = project_dir("orchestrate", {
      ["game/main.lua"] = "return 1\n",
      ["game/conf.lua"] = "return 2\n",
      ["game/love.project.lua"] = table.concat({
        'return { format = "luanc-love-project", version = 1, name = "order",',
        '  entry = "main.lua", modules = { "main.lua" }, assets = {},',
        '  engine = { love = "11.5", snippets = "auto" },',
        '  runtime = { mode = "strict" }, optimize = 1 }',
      }, "\n") .. "\n",
    })
    local love_src = engine(dir)
    local sdk_dir = stub_sdk(dir)
    local plan = love.plan({
      game = util.join(dir, "game"),
      engine = love_src,
      sdk = sdk_dir,
      build_dir = util.join(dir, "build"),
    })
    local artifact = love.build(plan, { jobs = 1, require_toolchain = false })
    t.ok(util.exists(artifact.registry), "registry generated")
    t.ok(util.exists(artifact.meta), "AOT meta generated")
    t.ok(util.exists(artifact.executable), "executable built")
    -- A second registry generation with unchanged sources is byte-identical.
    local before = util.read_file(artifact.registry)
    local registry2 = love.registry(plan)
    t.eq(util.read_file(registry2), before)
    local out = love.package(plan, artifact, { require_toolchain = false })
    t.ok(util.exists(util.join(out, "README")), "package assembled")
    t.ok(util.exists(util.join(out, "love-native.json")), "package manifest written")
    t.contains(util.read_file(util.join(out, "love-native.json")),
      '"runtime_abi": "luanc-dynamic-6"')
    local ok = love.run(plan, artifact, { require_toolchain = false })
    t.eq(ok, true)
  end)
end)

t.describe("love native android contract", function()
  local function android_fixture(name, manifest_extra)
    local dir = util.join(ROOT, "build/tests/love/android-" .. RUN_ID .. "/" .. name)
    util.remove_all(dir, ROOT)
    local manifest = table.concat({
      'return { format = "luanc-love-project", version = 1, name = "androidgame",',
      '  entry = "main.lua", modules = { "main.lua" }, assets = {},',
      '  engine = { love = "11.5", snippets = "auto" }, runtime = { mode = "strict" },',
      '  target = { os = "android" }, optimize = 1,',
      '  android = {',
      '    application_id = "org.example.androidgame",',
      '    name = "Android Game", version_code = 2, version_name = "2.0",',
      '    min_sdk = 24, target_sdk = 34, compile_sdk = 34,',
      '    orientation = "fullSensor", permissions = { "android.permission.INTERNET" },',
      '    icon = "icon.png",',
      '  },',
      manifest_extra or "",
      '}',
    }, "\n") .. "\n"
    util.write_file(util.join(dir, "game/main.lua"), "return 1\n")
    util.write_file(util.join(dir, "game/love.project.lua"), manifest)
    util.write_file(util.join(dir, "game/icon.png"), "png\n")
    local engine = util.join(dir, "deps/love")
    util.write_file(util.join(engine, "src/love.cpp"), "-- engine\n")
    util.write_file(util.join(engine, "src/common/version.h"),
      '#define LOVE_VERSION_STRING "11.5"\n')
    util.write_file(util.join(engine, "src/common/android.cpp"), "// android\n")
    util.write_file(util.join(engine, "Android.mk"), "LOCAL_MODULE := liblove\n")
    util.write_file(util.join(engine, "CMakeLists.txt"),
      "project(love)\n# LUANC_SDK_DIR\n")
    local sdk = util.join(dir, "sdk")
    local function w(rel, text)
      util.write_file(util.join(sdk, rel), text)
    end
    w("tools/love_aot.lua", [[
local out, target_os, target_arch
for i = 1, #arg do
  if arg[i] == "--out" then out = arg[i + 1] end
  if arg[i] == "--target-os" then target_os = arg[i + 1] end
  if arg[i] == "--target-arch" then target_arch = arg[i + 1] end
end
assert(out, "stub: --out")
local f = assert(io.open(out, "wb")); f:write("/* stub registry */\n"); f:close()
io.write("love-native stub love=11.5 target=" .. tostring(target_os) .. "-" ..
  tostring(target_arch) .. " abi=luanc-dynamic-6 runtime=stub compiler=test\n")
]])
    w("tools/love_native_cli.lua", "-- cli\n")
    w("tools/install_sdk.sh", "#!/bin/sh\n")
    w("love/love_native_build.sh", "#!/bin/sh\nexit 1\n")
    w("love/package_love_native.sh", "#!/bin/sh\nexit 1\n")
    w("love/android/love_android_build.sh", [[
#!/usr/bin/env bash
set -euo pipefail
love_src=$1; build=$2; registry=$3; sdk=$4; abi=$5; shift 5
args=""
while [ $# -gt 0 ]; do args="$args $1=$2"; shift 2; done
mkdir -p "$build/android/$abi"
printf '%s\n' "$args" > "$build/android/$abi/builder-args.txt"
printf 'apk-noop\n' > "$build/android/$abi/fake-$abi.apk"
echo "apk: $build/android/$abi/fake-$abi.apk"
echo "metadata: $build/android/$abi/love-android.json"
echo "sha256: 0000000000000000000000000000000000000000000000000000000000000000"
]])
    w("love/android/audit_love_android.sh", "#!/bin/sh\nexit 0\n")
    w("love/android/love_android_package.sh", [[
#!/usr/bin/env bash
set -euo pipefail
apk=$1; meta=$2; out=$3
mkdir -p "$out"
cp "$apk" "$out/"
printf 'package-noop\n' > "$out/README.txt"
]])
    w("love/android/love_android_run.sh", "#!/bin/sh\necho run-stub \"$@\" > \"$LOVE_ANDROID_RUN_LOG\"\nexit 0\n")
    w("love/android/patches/0001-love-android-luanc.patch", "-- patch\n")
    w("love/android/patches/0002-love-android-project.patch", "-- patch\n")
    w("love/android/patches/0003-sdl-android-luanc-jni-proxy.patch", "-- patch\n")
    w("runtime/luanc_rt.h", "/* runtime */\n")
    w("runtime/luanc_rt.c", '#define LNC_DYNABI "luanc-dynamic-6"\n')
    w("share/luanc/src/luanc/backend/c/emit.lua",
      'local M = {}\nM.DYNABI = "luanc-dynamic-6"\nreturn M\n')
    w("include/luanc/lnc.h",
      '#define LNC_SDK_VERSION "0.1.0"\n#define LNC_ABI_VERSION 1\n')
    w("src/lnc_api.c", "/* sdk */\n")
    w("src/lnc_aux.c", "/* aux */\n")
    w("VERSION", "sdk 0.1.0\nabi 1\n")
    local plan = love.plan({
      game = util.join(dir, "game"), engine = engine, sdk = sdk,
      build_dir = util.join(dir, "build"), platform = "android",
    })
    return plan, dir
  end

  t.it("normalizes Android ABIs and CLI options", function()
    local a = love.android_abi_list("arm64")
    t.eq(#a, 1); t.eq(a[1], "arm64-v8a")
    local b = love.android_abi_list("x86_64")
    t.eq(#b, 1); t.eq(b[1], "x86_64")
    t.eq(#love.android_abi_list("all"), 2)
    t.eq(love.android_abi_list("mips"), nil)
    local cli = require("luamake.cli")
    local opts, positional = cli.parse_args({
      "love", "check", "--platform", "android", "--abi=x86_64",
      "--serial", "emulator-5554", "--timeout", "30", "--detach",
      "--out", "dist",
    })
    t.eq(opts.platform, "android")
    t.eq(opts.abi, "x86_64")
    t.eq(opts.serial, "emulator-5554")
    t.eq(opts.timeout, 30)
    t.eq(opts.detach, true)
    t.eq(opts.out, "dist")
    t.eq(positional[1], "love")
    t.eq(positional[2], "check")
  end)

  t.it("validates the android manifest block and reports every diagnostic", function()
    local plan = android_fixture("valid")
    love.check(plan, { require_toolchain = false })
    t.eq(plan.platform, "android")
    t.eq(plan.android_config.application_id, "org.example.androidgame")
    t.eq(plan.android_config.min_sdk, 24)
    t.eq(plan.android_config.orientation, "fullSensor")
    t.eq(plan.android_config.permissions[1], "android.permission.INTERNET")
    t.ok(util.exists(plan.android_config.icon), "android icon resolved")

    local bad, baddir = android_fixture("bad")
    util.write_file(util.join(bad.game.dir, "love.project.lua"), table.concat({
      'return { format = "luanc-love-project", version = 1, name = "g",',
      '  entry = "main.lua", modules = { "main.lua" }, assets = {},',
      '  engine = { love = "11.5" }, runtime = { mode = "strict" },',
      '  target = { os = "linux" }, optimize = 1,',
      '  android = { application_id = "Not An Id", min_sdk = 10, target_sdk = 5,',
      '    orientation = "sideways", icon = "missing.png", permissions = { "bad" } } }',
    }, "\n") .. "\n")
    local plan2 = love.plan({
      game = util.join(baddir, "game"), engine = util.join(baddir, "deps/love"),
      sdk = util.join(baddir, "sdk"), build_dir = util.join(baddir, "build"),
      platform = "android",
    })
    local ok, err = pcall(love.check, plan2, { require_toolchain = false })
    t.not_ok(ok)
    local msg = tostring(err)
    t.contains(msg, "differs from --platform android")
    t.contains(msg, "android.application_id")
    t.contains(msg, "android.min_sdk must be >= 21")
    t.contains(msg, "android.target_sdk")
    t.contains(msg, "android.orientation")
    t.contains(msg, "android.icon not found")
    t.contains(msg, "android.permissions[1]")
  end)

  t.it("refuses target.arch that contradicts the selected ABI", function()
    local plan = android_fixture("arch-mismatch")
    local manifest = util.read_file(util.join(plan.game.dir, "love.project.lua"))
    manifest = manifest:gsub('target = { os = "android" }',
      'target = { os = "android", arch = "arm64" }')
    util.write_file(util.join(plan.game.dir, "love.project.lua"), manifest)
    plan = love.plan({ game = plan.game.dir, engine = plan.engine, sdk = plan.sdk,
      build_dir = plan.build_dir, platform = "android" })
    local ok, err = pcall(love.check, plan, { abi = "x86_64", require_toolchain = false })
    t.not_ok(ok)
    t.contains(tostring(err), "does not match --abi")
  end)

  t.it("builds Android APKs per ABI, stages assets and packages outputs", function()
    local plan, dir = android_fixture("build")
    local artifact = love.build(plan, {
      abi = "x86_64", mode = "debug", jobs = 1, require_toolchain = false,
    })
    t.eq(artifact.platform, "android")
    t.eq(#artifact.apks, 1)
    t.eq(artifact.apks[1].abi, "x86_64")
    t.ok(util.exists(artifact.apks[1].apk), "APK artifact recorded")
    local meta = util.read_file(artifact.apks[1].meta) or ""
    t.contains(meta, "target=android-x86_64")
    local args = util.read_file(util.join(dir, "build/android/x86_64/builder-args.txt"))
      or ""
    t.contains(args, "--application-id=org.example.androidgame")
    t.contains(args, "--min-sdk=24")
    t.contains(args, "--target-sdk=34")
    t.contains(args, "--orientation=fullSensor")
    t.contains(args, "--permission=android.permission.INTERNET")
    t.contains(args, "--mode=debug")
    t.ok(util.exists(util.join(dir, "build/android/gamedata/icon.png")),
      "staged assets passed to builder")
    local out = love.package(plan, artifact, { require_toolchain = false })
    t.ok(util.exists(util.join(out, "fake-x86_64.apk")), "packaged APK")
    t.ok(util.exists(util.join(out, "README.txt")), "packaged metadata")
    t.eq(artifact.apks[1].sha256,
      "0000000000000000000000000000000000000000000000000000000000000000")

    local run_log = util.join(dir, "run-args.txt")
    local old = os.getenv("LOVE_ANDROID_RUN_LOG")
    os.execute("LOVE_ANDROID_RUN_LOG=" .. util.shell_quote(run_log))
    -- Run stub reads the log path from the environment of the spawned shell.
    util.write_file(util.join(plan.sdk, "love/android/love_android_run.sh"),
      "#!/bin/sh\nprintf '%s\\n' \"$@\" > " .. util.shell_quote(run_log) .. "\nexit 0\n")
    local ok = love.run(plan, artifact, {
      require_toolchain = false, serial = "emulator-5554", timeout = 12,
    })
    t.ok(ok, "run orchestration succeeded")
    local run_args = util.read_file(run_log) or ""
    t.contains(run_args, "--application-id")
    t.contains(run_args, "org.example.androidgame")
    t.contains(run_args, "emulator-5554")
    t.contains(run_args, "--timeout")
  end)

  t.it("builds both ABIs and refuses running a multi-APK artifact without --abi", function()
    local plan = android_fixture("all-abis")
    local artifact = love.build(plan, {
      abi = "all", mode = "release", jobs = 1, require_toolchain = false,
    })
    t.eq(#artifact.apks, 2)
    t.eq(artifact.apks[1].abi, "arm64-v8a")
    t.eq(artifact.apks[2].abi, "x86_64")
    local meta1 = util.read_file(artifact.apks[1].meta) or ""
    t.contains(meta1, "target=android-arm64")
    local meta2 = util.read_file(artifact.apks[2].meta) or ""
    t.contains(meta2, "target=android-x86_64")
    local ok, err = pcall(love.run, plan, artifact, { require_toolchain = false })
    t.not_ok(ok)
    t.contains(tostring(err), "multiple APKs")
    local out = love.package(plan, artifact, { require_toolchain = false })
    t.ok(util.exists(util.join(out, "arm64-v8a/fake-arm64-v8a.apk")))
    t.ok(util.exists(util.join(out, "x86_64/fake-x86_64.apk")))
  end)

  t.it("reports missing Android application id and missing SDK Android tools", function()
    local plan = android_fixture("missing-id")
    local manifest = util.read_file(util.join(plan.game.dir, "love.project.lua"))
    manifest = manifest:gsub('application_id = "org.example.androidgame",', "")
    util.write_file(util.join(plan.game.dir, "love.project.lua"), manifest)
    plan = love.plan({ game = plan.game.dir, engine = plan.engine, sdk = plan.sdk,
      build_dir = plan.build_dir, platform = "android" })
    local ok, err = pcall(love.check, plan, { require_toolchain = false })
    t.not_ok(ok)
    t.contains(tostring(err), "android.application_id is required")

    local plan2 = android_fixture("missing-tools")
    os.remove(util.join(plan2.sdk, "love/android/audit_love_android.sh"))
    local ok2, err2 = pcall(love.check, plan2, { require_toolchain = false })
    t.not_ok(ok2)
    t.contains(tostring(err2), "audit_love_android.sh")
  end)
end)
