-- Distribution builder for TermLib and luamake (source candidates).
--
--   lua tools/dist.lua package              build both source tarballs
--   lua tools/dist.lua install PREFIX       install luamake under PREFIX
--   lua tools/dist.lua uninstall PREFIX     remove exactly what was installed
--   lua tools/dist.lua verify DIR          check a tree against its MANIFEST
--
-- Archives are reproducible (sorted members, zero mtime/owner, normalized
-- modes independent of umask) and every distribution ships a MANIFEST of
-- per-file SHA-256 plus a SHA256SUMS file.
-- Nothing is published: the output stays under build/dist.

local script = arg[0] or ""
local root = script:match("^(.*)[/\\]tools[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/?.lua;" .. root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local util = require("luamake.util")
local sha256 = require("luamake.sha256")

local OUT = root .. "/build/dist"

local TERMLIB_MEMBERS = {
  "LICENSE", "README.md", "CHANGELOG.md", "xmake.lua", "termlib-0.5.0-1.rockspec",
  "src", "luamake", "bin", "shared", "studio", "apps", "data", "corpus",
  "docs", "examples", "tests", "tools", "benchmarks",
}

local LUAMAKE_MEMBERS = {
  "LICENSE", "README.md", "CHANGELOG.md",
  "luamake", "bin/luamake", "shared",
  "tools/dist.lua",
  "docs/luamake.md", "docs/xmake-compatibility.md", "docs/xmake-reference.md",
  "docs/extensions.md", "docs/distribution.md", "docs/stability.md",
  "examples/extensions/luamake-extension", "examples/repository",
}

local function termlib_version()
  return (util.read_file(root .. "/xmake.lua") or ""):match('set_version%("([^"]+)"') or "0.0.0"
end

local function luamake_version()
  return (util.read_file(root .. "/luamake/init.lua") or ""):match('version = "([^"]+)"') or "0.0.0"
end

local function exists(rel)
  return util.exists(util.join(root, rel))
end

--- Validate a manifest/archive-relative member path. Every path read from a
-- manifest must stay inside the prefix/tree it belongs to: no absolute paths,
-- no `..`/`.` components, no backslashes and no non-normalized spelling. A
-- tampered manifest can therefore never make install/uninstall touch files
-- outside the prefix or make verify read outside the tree.
local function safe_member(rel)
  if type(rel) ~= "string" or rel == "" then return false end
  if rel:find("%z", 1, true) or rel:find("\\", 1, true) then return false end
  if rel:sub(1, 1) == "/" or rel:match("^%a:") then return false end
  for part in rel:gmatch("[^/]+") do
    if part == ".." or part == "." then return false end
  end
  if rel:match("^/") or rel:match("/$") or rel:find("//", 1, true) then return false end
  return util.normalize(rel) == rel
end

local function read_manifest(path, label)
  local text = util.read_file(path)
  if not text then return nil end
  local entries = {}
  for line in text:gmatch("[^\n]+") do
    if not safe_member(line) then
      error("unsafe manifest entry in " .. label .. ": " .. string.format("%q", line), 0)
    end
    entries[#entries + 1] = line
  end
  return entries
end

local function prune_empty_dirs(dirs)
  local sorted = {}
  for dir in pairs(dirs) do sorted[#sorted + 1] = dir end
  table.sort(sorted, function(a, b) return #a > #b end)
  for _, dir in ipairs(sorted) do
    util.exec("rmdir " .. util.shell_quote(dir) .. " 2>/dev/null")
  end
end

local function collect_dirs(prefix, path, dirs)
  local dir = util.dirname(path)
  while dir ~= "." and dir ~= prefix do
    dirs[dir] = true
    dir = util.dirname(dir)
  end
end

--- Copy every file of `rel` (a file or a directory) into `stage`, keeping the
-- relative layout. Returns the copied relative paths.
local function has_component(path, name)
  if path == name then return true end
  if path:sub(1, #name + 1) == name .. "/" then return true end
  return path:find("/" .. name .. "/", 1, true) ~= nil
end

--- Local build outputs, caches and bytecode created by app/test runs must
-- never ship in a source archive (Lua patterns have no `(^|/)` alternation;
-- check whole path components explicitly).
local function excluded_member(member)
  if has_component(member, "__pycache__") or has_component(member, "build")
    or has_component(member, ".luamake") or has_component(member, ".xmake") then
    return true
  end
  return member:match("%.py[co]$") ~= nil
end

local function copy_member(stage, rel)
  local source = util.join(root, rel)
  local copied = {}
  if util.is_dir(source) then
    for _, file in ipairs(util.list_files(source)) do
      local member = util.relative(root, file)
      if not excluded_member(member) then
        local target = util.join(stage, member)
        util.copy_file(file, target)
        copied[#copied + 1] = member
      end
    end
  else
    util.copy_file(source, util.join(stage, rel))
    copied[#copied + 1] = rel
  end
  return copied
end

local function file_sha(path)
  local data = util.read_file(path)
  if not data then error("cannot read " .. path, 0) end
  return sha256.sha256(data)
end

local function write_manifest(stage)
  local lines = {}
  for _, file in ipairs(util.list_files(stage)) do
    lines[#lines + 1] = file_sha(file) .. "  " .. util.relative(stage, file)
  end
  table.sort(lines)
  util.write_file(util.join(stage, "MANIFEST.sha256"), table.concat(lines, "\n") .. "\n")
  return #lines
end

local function package_one(name, members, extra)
  local stage = util.join(OUT, "stage", name)
  util.remove_all(stage, root)
  util.mkdir_p(stage)
  local copied = 0
  for _, rel in ipairs(members) do
    if exists(rel) then copied = copied + #copy_member(stage, rel) end
  end
  if extra then extra(stage) end
  -- the launcher must stay executable inside the archive
  if util.exists(util.join(stage, "bin/luamake")) then
    util.chmod_x(util.join(stage, "bin/luamake"))
  end
  local count = write_manifest(stage)
  local archive = util.join(OUT, name .. ".tar.gz")
  os.remove(archive)
  local ok = util.exec("tar -czf " .. util.shell_quote(archive)
    .. " --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner"
    .. " --mode=u=rwX,go=rX"
    .. " -C " .. util.shell_quote(util.join(OUT, "stage")) .. " " .. util.shell_quote(name))
  if not ok then error("tar failed for " .. name, 0) end
  local digest = file_sha(archive)
  util.write_file(archive .. ".sha256", digest .. "  " .. name .. ".tar.gz\n")
  print(string.format("%s.tar.gz  %d files  sha256 %s", name, count, digest))
  return digest
end

local function cmd_package()
  util.mkdir_p(OUT)
  local termlib = package_one("termlib-" .. termlib_version(), TERMLIB_MEMBERS)
  local luamake = package_one("luamake-" .. luamake_version(), LUAMAKE_MEMBERS)
  util.write_file(util.join(OUT, "SHA256SUMS"),
    termlib .. "  termlib-" .. termlib_version() .. ".tar.gz\n"
    .. luamake .. "  luamake-" .. luamake_version() .. ".tar.gz\n")
  print("wrote " .. util.join(OUT, "SHA256SUMS"))
end

-- ---------------------------------------------------------------------------
-- luamake install / uninstall
-- ---------------------------------------------------------------------------
-- The launcher resolves its root as bin/.., so installing bin/luamake and the
-- luamake/ tree under the same prefix is enough for the tool to run from it.

local MANIFEST_REL = "share/luamake/installed.manifest"

local function cmd_install(prefix)
  prefix = util.normalize(prefix or "")
  if not prefix or prefix == "" then error("install needs a prefix", 0) end
  local manifest_path = util.join(prefix, MANIFEST_REL)
  -- Validate an existing manifest before touching the prefix: it records the
  -- previous installation used to remove orphans on upgrade.
  local old = read_manifest(manifest_path, "installed manifest") or {}
  local old_set = {}
  for _, rel in ipairs(old) do old_set[rel] = true end

  local manifest = {}
  local function install_one(source, rel)
    if not safe_member(rel) then error("unsafe install path: " .. tostring(rel), 0) end
    util.copy_file(source, util.join(prefix, rel))
    manifest[#manifest + 1] = rel
  end
  util.mkdir_p(util.join(prefix, "bin"))
  install_one(util.join(root, "bin/luamake"), "bin/luamake")
  util.chmod_x(util.join(prefix, "bin/luamake"))
  for _, tree in ipairs({ "luamake", "shared" }) do
    local base = util.join(root, tree)
    if util.is_dir(base) then
      for _, rel in ipairs(util.list_files(base)) do
        install_one(rel, util.relative(root, rel))
      end
    end
  end
  table.sort(manifest)
  local new_set = {}
  for _, rel in ipairs(manifest) do new_set[rel] = true end
  -- Upgrade: remove files the previous installation shipped that this one no
  -- longer ships. User files in the prefix are not in the manifest and are
  -- never touched.
  local dirs = {}
  for _, rel in ipairs(old) do
    if not new_set[rel] then
      local path = util.join(prefix, rel)
      if util.exists(path) then os.remove(path) end
      collect_dirs(prefix, path, dirs)
    end
  end
  local manifest_dir = util.dirname(manifest_path)
  while manifest_dir ~= "." and manifest_dir ~= prefix do
    dirs[manifest_dir] = true
    manifest_dir = util.dirname(manifest_dir)
  end
  util.write_file_if_changed(manifest_path, table.concat(manifest, "\n") .. "\n")
  prune_empty_dirs(dirs)
  print(string.format("installed luamake %s under %s (%d files)",
    luamake_version(), prefix, #manifest))
end

local function cmd_uninstall(prefix)
  prefix = util.normalize(prefix or "")
  if not prefix or prefix == "" then error("uninstall needs a prefix", 0) end
  local manifest_path = util.join(prefix, MANIFEST_REL)
  -- Read and validate the complete manifest first: an unsafe entry aborts
  -- before any file is removed.
  local entries = read_manifest(manifest_path, "installed manifest")
  if not entries then error("no luamake installation under " .. prefix, 0) end
  local removed, dirs = 0, {}
  for _, rel in ipairs(entries) do
    local path = util.join(prefix, rel)
    if util.exists(path) then
      os.remove(path)
      removed = removed + 1
    end
    collect_dirs(prefix, path, dirs)
  end
  os.remove(manifest_path)
  local manifest_dir = util.dirname(manifest_path)
  while manifest_dir ~= "." and manifest_dir ~= prefix do
    dirs[manifest_dir] = true
    manifest_dir = util.dirname(manifest_dir)
  end
  prune_empty_dirs(dirs)
  print(string.format("removed %d files from %s", removed, prefix))
end

-- ---------------------------------------------------------------------------
-- native distribution (LuaNC + natively compiled LuaMake)
-- ---------------------------------------------------------------------------
-- Built from this checkout with tools/native_build.lua; installed from an
-- unpacked archive so the prefix never depends on the development tree.

local NATIVE_MANIFEST_REL = "share/luamake-native/installed.manifest"

local function cmd_native()
  package.path = root .. "/tools/?.lua;" .. package.path
  local built = require("native_build").build({ root = root })
  local name = "termlib-native-" .. termlib_version()
  package_one(name, {}, function(stage)
    util.mkdir_p(util.join(stage, "bin"))
    util.copy_file(built.cli, util.join(stage, "bin/luanc"))
    util.chmod_x(util.join(stage, "bin/luanc"))
    -- Single-executable form of `luanc run`: build tools quote it as LUA.
    util.copy_file(util.join(root, "compiler/tools/luanc-run"), util.join(stage, "bin/luanc-run"))
    util.chmod_x(util.join(stage, "bin/luanc-run"))
    util.copy_file(built.luamake, util.join(stage, "bin/luamake"))
    util.chmod_x(util.join(stage, "bin/luamake"))
    -- LuaMake sources: the package install driver is a separate script and
    -- the runtime locates them next to the executable.
    for _, file in ipairs(util.list_files(util.join(root, "luamake"))) do
      util.copy_file(file, util.join(stage, util.relative(root, file)))
    end
    -- C runtime used when compiling dynamic chunks.
    for _, file in ipairs(util.list_files(built.runtime)) do
      util.copy_file(file, util.join(stage, "share/luanc/runtime",
        util.relative(built.runtime, file)))
    end
    -- The six applications, compiled natively from the same manifests the
    -- PTY smoke test uses.
    local apps = require("native_apps")
    local appdir = util.join(stage, "apps")
    for _, app in ipairs(apps.APPS) do
      local path, err = apps.compile(root, util.join(OUT, "apps-build"), app)
      if not path then error("native app " .. app.name .. " failed: " .. tostring(err), 0) end
      util.mkdir_p(appdir)
      util.copy_file(path, util.join(appdir, app.name))
      util.chmod_x(util.join(appdir, app.name))
    end
    -- Self-contained installer: a small POSIX C program, so installing and
    -- uninstalling a prefix never needs a Lua interpreter.
    local installer = util.join(OUT, "luamake-native-install")
    if not util.exec("cc -O2 -o " .. util.shell_quote(installer) .. " "
      .. util.shell_quote(util.join(root, "tools/native_install.c"))) then
      error("cannot build the native installer", 0)
    end
    util.copy_file(installer, util.join(stage, "bin/luamake-native-install"))
    util.chmod_x(util.join(stage, "bin/luamake-native-install"))
    for _, rel in ipairs({ "docs/luanc.md", "docs/HANDOFF_G10.md", "docs/INSTALL.md",
      "README.md", "LICENSE" }) do
      if exists(rel) then util.copy_file(util.join(root, rel), util.join(stage, rel)) end
    end
    -- The installer/uninstaller travels inside the artifact: a prefix can be
    -- installed and removed without the original checkout (a host Lua
    -- interpreter is still needed to run it; the installed stack has none).
    util.copy_file(util.join(root, "tools/dist.lua"),
      util.join(stage, "share/luamake-native/dist.lua"))
  end)
end

local function cmd_native_install(prefix, tree)
  prefix = util.normalize(prefix or "")
  if prefix == "" or not tree then
    error("native-install needs PREFIX and an unpacked native tree", 0)
  end
  if not util.is_dir(tree) then error("not a directory: " .. tostring(tree), 0) end
  local manifest_path = util.join(prefix, NATIVE_MANIFEST_REL)
  local old = read_manifest(manifest_path, "native installed manifest") or {}
  local manifest = {}
  for _, file in ipairs(util.list_files(tree)) do
    local rel = util.relative(tree, file)
    if rel ~= "MANIFEST.sha256" then
      if not safe_member(rel) then error("unsafe tree path: " .. tostring(rel), 0) end
      local dest = util.join(prefix, rel)
      util.copy_file(file, dest)
      if rel:match("^bin/") or rel:match("^apps/") then util.chmod_x(dest) end
      manifest[#manifest + 1] = rel
    end
  end
  table.sort(manifest)
  local new_set = {}
  for _, rel in ipairs(manifest) do new_set[rel] = true end
  local dirs = {}
  for _, rel in ipairs(old) do
    if not new_set[rel] then
      local path = util.join(prefix, rel)
      if util.exists(path) then os.remove(path) end
      collect_dirs(prefix, path, dirs)
    end
  end
  local manifest_dir = util.dirname(manifest_path)
  while manifest_dir ~= "." and manifest_dir ~= prefix do
    dirs[manifest_dir] = true
    manifest_dir = util.dirname(manifest_dir)
  end
  util.write_file_if_changed(manifest_path, table.concat(manifest, "\n") .. "\n")
  prune_empty_dirs(dirs)
  print(string.format("installed %d files under %s", #manifest, prefix))
end

local function cmd_native_uninstall(prefix)
  prefix = util.normalize(prefix or "")
  if prefix == "" then error("native-uninstall needs a prefix", 0) end
  local manifest_path = util.join(prefix, NATIVE_MANIFEST_REL)
  local entries = read_manifest(manifest_path, "native installed manifest")
  if not entries then error("no native luamake installation under " .. prefix, 0) end
  local removed, dirs = 0, {}
  for _, rel in ipairs(entries) do
    local path = util.join(prefix, rel)
    if util.exists(path) then
      os.remove(path)
      removed = removed + 1
    end
    collect_dirs(prefix, path, dirs)
  end
  os.remove(manifest_path)
  local manifest_dir = util.dirname(manifest_path)
  while manifest_dir ~= "." and manifest_dir ~= prefix do
    dirs[manifest_dir] = true
    manifest_dir = util.dirname(manifest_dir)
  end
  prune_empty_dirs(dirs)
  print(string.format("removed %d files from %s", removed, prefix))
end

local function cmd_verify(dir)
  local text = util.read_file(util.join(dir, "MANIFEST.sha256"))
  if not text then error("no MANIFEST.sha256 in " .. dir, 0) end
  local checked, bad, seen = 0, {}, {}
  for line in text:gmatch("[^\n]+") do
    local want, rel = line:match("^(%x+)  (.+)$")
    if not want or not safe_member(rel) then
      error("malformed or unsafe manifest entry: " .. string.format("%q", line), 0)
    end
    if seen[rel] then error("duplicate manifest entry: " .. rel, 0) end
    seen[rel] = true
    local got = file_sha(util.join(dir, rel))
    checked = checked + 1
    if got ~= want then bad[#bad + 1] = rel end
  end
  if #bad > 0 then
    for _, rel in ipairs(bad) do io.stderr:write("MISMATCH " .. rel .. "\n") end
    error(string.format("%d of %d files do not match", #bad, checked), 0)
  end
  print(string.format("ok: %d files verified", checked))
end

local command = arg[1] or "package"
if command == "package" then cmd_package()
elseif command == "native" then cmd_native()
elseif command == "native-install" then cmd_native_install(arg[2], arg[3])
elseif command == "native-uninstall" then cmd_native_uninstall(arg[2])
elseif command == "install" then cmd_install(arg[2])
elseif command == "uninstall" then cmd_uninstall(arg[2])
elseif command == "verify" then cmd_verify(arg[2])
else
  io.stderr:write("usage: lua tools/dist.lua package|native|install PREFIX|uninstall PREFIX"
    .. "|native-install PREFIX TREE|native-uninstall PREFIX|verify DIR\n")
  os.exit(2)
end
