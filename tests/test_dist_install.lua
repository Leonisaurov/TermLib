-- Transactional/recoverable Lua distribution installer tests.
local t = require("harness")
local util = require("luamake.util")
local installer = require("tools.dist_install")

local ROOT = t.root or "."
local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())
local BASE = util.join(ROOT, "build/tests/dist-install/run-" .. RUN_ID)
local MANIFEST = "share/luamake/installed.manifest"

local function fixture(name)
  local dir = util.join(BASE, name)
  util.remove_all(dir, ROOT)
  return dir
end

local function stage_builder(files)
  return function(stage)
    local entries = {}
    for rel, content in pairs(files) do
      util.write_file(util.join(stage, rel), content)
      entries[#entries + 1] = rel
    end
    table.sort(entries)
    return entries
  end
end

local function read(path)
  return util.read_file(path)
end

local function assert_old(prefix)
  t.eq(read(util.join(prefix, "bin/tool")), "old tool\n", "old bin")
  t.eq(read(util.join(prefix, "share/data.txt")), "old data\n", "old data")
  t.eq(read(util.join(prefix, "lib/a.lua")), "old lib\n", "old lib")
  t.eq(read(util.join(prefix, MANIFEST)),
    "bin/tool\nlib/a.lua\nshare/data.txt\n", "old manifest")
  t.eq(read(util.join(prefix, "user.txt")), "user\n", "user file")
end

local V1 = {
  ["bin/tool"] = "old tool\n",
  ["share/data.txt"] = "old data\n",
  ["lib/a.lua"] = "old lib\n",
}
local V2 = {
  ["bin/tool"] = "new tool\n",
  ["share/data.txt"] = "new data\n",
  ["lib/new.lua"] = "new lib\n",
}

local function no_temp(prefix)
  for _, name in ipairs({ installer.STAGE, installer.ROLLBACK, installer.LOCK }) do
    t.not_ok(util.exists(util.join(prefix, name)), name .. " must not remain")
  end
end

t.describe("transactional distribution installer", function()
  t.it("installs, upgrades with orphan removal and preserves user files", function()
    local prefix = fixture("basic")
    local n1 = installer.install(prefix, MANIFEST, stage_builder(V1))
    t.eq(n1, 3)
    t.eq(read(util.join(prefix, "bin/tool")), "old tool\n")
    util.write_file(util.join(prefix, "user.txt"), "user\n")
    local n2 = installer.install(prefix, MANIFEST, stage_builder(V2))
    t.eq(n2, 3)
    t.eq(read(util.join(prefix, "bin/tool")), "new tool\n")
    t.eq(read(util.join(prefix, "lib/new.lua")), "new lib\n")
    t.not_ok(util.exists(util.join(prefix, "lib/a.lua")), "orphan removed")
    t.eq(read(util.join(prefix, "user.txt")), "user\n")
    no_temp(prefix)
    local removed = installer.uninstall(prefix, MANIFEST)
    t.eq(removed, 3)
    t.not_ok(util.exists(util.join(prefix, "bin/tool")))
    t.eq(read(util.join(prefix, "user.txt")), "user\n")
    no_temp(prefix)
  end)

  t.it("keeps the old install intact when staging fails", function()
    local prefix = fixture("stage-fail")
    installer.install(prefix, MANIFEST, stage_builder(V1))
    util.write_file(util.join(prefix, "user.txt"), "user\n")
    local ok, err = pcall(installer.install, prefix, MANIFEST, function(stage)
      util.write_file(util.join(stage, "bin/tool"), "partial")
      error("disk full", 0)
    end)
    t.not_ok(ok, "staging failure must abort")
    t.contains(tostring(err), "disk full")
    assert_old(prefix)
    no_temp(prefix)
  end)

  t.it("recovers from a crash during staging", function()
    local prefix = fixture("crash-stage")
    installer.install(prefix, MANIFEST, stage_builder(V1))
    util.write_file(util.join(prefix, "user.txt"), "user\n")
    local ok = pcall(installer.install, prefix, MANIFEST, stage_builder(V2),
      { crash_at = "stage" })
    t.not_ok(ok)
    t.ok(util.exists(util.join(prefix, installer.STAGE)), "stage left by simulated crash")
    assert_old(prefix)
    t.eq(installer.recover(prefix, MANIFEST), "removed_stage")
    assert_old(prefix)
    no_temp(prefix)
    installer.install(prefix, MANIFEST, stage_builder(V2))
    t.eq(read(util.join(prefix, "bin/tool")), "new tool\n")
  end)

  t.it("rolls back a crash while moving old files aside", function()
    local prefix = fixture("crash-moving-old")
    installer.install(prefix, MANIFEST, stage_builder(V1))
    util.write_file(util.join(prefix, "user.txt"), "user\n")
    local ok, err = pcall(installer.install, prefix, MANIFEST, stage_builder(V2),
      { crash_at = "moving_old" })
    t.not_ok(ok)
    t.ok(type(err) == "table" and err.simulated)
    t.eq(installer.recover(prefix, MANIFEST), "rolled_back_moving_old")
    assert_old(prefix)
    no_temp(prefix)
    installer.install(prefix, MANIFEST, stage_builder(V2))
    t.eq(read(util.join(prefix, "bin/tool")), "new tool\n")
  end)

  t.it("rolls back a crash while placing new files and restores unmanaged files", function()
    local prefix = fixture("crash-placing-new")
    installer.install(prefix, MANIFEST, stage_builder(V1))
    util.write_file(util.join(prefix, "user.txt"), "user\n")
    -- An unmanaged user file at a path the new version wants to install.
    util.write_file(util.join(prefix, "lib/new.lua"), "user content\n")
    local ok, err = pcall(installer.install, prefix, MANIFEST, stage_builder(V2),
      { crash_at = "placing_new" })
    t.not_ok(ok)
    t.ok(type(err) == "table" and err.simulated)
    -- The simulated crash happened after moving old files aside; recovery
    -- must remove new files, restore the unmanaged file and old install.
    t.eq(installer.recover(prefix, MANIFEST), "rolled_back_placing_new")
    assert_old(prefix)
    t.eq(read(util.join(prefix, "lib/new.lua")), "user content\n", "unmanaged file restored")
    t.not_ok(util.exists(util.join(prefix, "bin/new-orphan")))
    no_temp(prefix)
  end)

  t.it("preserves an unmanaged collision that the interrupted install had not reached", function()
    local prefix = fixture("crash-before-unmanaged-collision")
    installer.install(prefix, MANIFEST, stage_builder(V1))
    util.write_file(util.join(prefix, "user.txt"), "user\n")
    util.write_file(util.join(prefix, "z-user/data.txt"), "user content\n")
    local next_version = {
      ["bin/new-tool"] = "new tool\n",
      ["z-user/data.txt"] = "managed replacement\n",
    }
    local ok, err = pcall(installer.install, prefix, MANIFEST,
      stage_builder(next_version), { crash_at = "placing_new" })
    t.not_ok(ok, "simulated interruption must abort the install")
    t.ok(type(err) == "table" and err.simulated)
    -- The crash limit stops after bin/new-tool. z-user/data.txt still exists
    -- untouched in the prefix and its staged replacement is still in stage.
    t.eq(read(util.join(prefix, "z-user/data.txt")), "user content\n")
    t.eq(installer.recover(prefix, MANIFEST), "rolled_back_placing_new")
    assert_old(prefix)
    t.eq(read(util.join(prefix, "z-user/data.txt")), "user content\n",
      "unreached unmanaged collision survives recovery")
    no_temp(prefix)
  end)

  t.it("repeats placing-new recovery after interruption during journal cleanup", function()
    local prefix = fixture("recovery-interrupted-after-restore")
    local old_tree = {
      ["b-managed/keep.txt"] = "old managed content\n",
    }
    installer.install(prefix, MANIFEST, stage_builder(old_tree))
    util.chmod_x(util.join(prefix, "b-managed/keep.txt"))
    util.write_file(util.join(prefix, "a-user/keep.txt"), "user content\n")
    local next_version = {
      ["a-user/keep.txt"] = "new managed user path\n",
      ["b-managed/keep.txt"] = "new managed content\n",
      ["z-new/file.txt"] = "new file\n",
    }
    local ok, err = pcall(installer.install, prefix, MANIFEST,
      stage_builder(next_version), { crash_at = "placing_new" })
    t.not_ok(ok, "simulated install interruption must abort")
    t.ok(type(err) == "table" and err.simulated)

    local rollback = util.join(prefix, installer.ROLLBACK)
    local managed_backup = util.join(rollback, "tree/b-managed/keep.txt")
    local remove_all = util.remove_all
    local interrupted = false
    util.remove_all = function(path, root)
      if path == rollback and not interrupted then
        interrupted = true
        t.ok(os.remove(managed_backup), "cleanup deleted a rollback backup first")
        error("simulated recovery interruption before journal cleanup", 0)
      end
      return remove_all(path, root)
    end
    local first_ok = pcall(installer.recover, prefix, MANIFEST)
    util.remove_all = remove_all
    t.not_ok(first_ok, "first recovery must stop after restoring files")
    t.ok(interrupted, "recovery reached the injected interruption")
    t.eq(read(util.join(rollback, "phase")), "restored\n",
      "cleanup-only phase is durable before transient deletion")
    t.eq(read(util.join(prefix, "a-user/keep.txt")), "user content\n")
    t.eq(read(util.join(prefix, "b-managed/keep.txt")), "old managed content\n")
    t.ok(util.exec("test -x " .. util.shell_quote(util.join(prefix, "b-managed/keep.txt"))),
      "old executable mode survives restoration")

    t.eq(installer.recover(prefix, MANIFEST), "cleaned_rollback")
    t.eq(read(util.join(prefix, MANIFEST)),
      "b-managed/keep.txt\n", "old manifest restored")
    t.eq(read(util.join(prefix, "a-user/keep.txt")), "user content\n",
      "user collision remains after repeated recovery")
    t.eq(read(util.join(prefix, "b-managed/keep.txt")), "old managed content\n",
      "managed file remains after repeated recovery")
    t.ok(util.exec("test -x " .. util.shell_quote(util.join(prefix, "b-managed/keep.txt"))),
      "old executable mode remains after repeated recovery")
    t.not_ok(util.exists(util.join(prefix, "z-new/file.txt")),
      "new-only file removed after repeated recovery")
    no_temp(prefix)
  end)

  t.it("rolls back automatically when placing new files fails for real", function()
    local prefix = fixture("real-fail")
    installer.install(prefix, MANIFEST, stage_builder(V1))
    util.write_file(util.join(prefix, "user.txt"), "user\n")
    -- A directory at a new file path cannot be replaced by a file rename.
    util.mkdir_p(util.join(prefix, "lib/new.lua"))
    local ok, err = pcall(installer.install, prefix, MANIFEST, stage_builder(V2))
    t.not_ok(ok, "install over a directory must fail")
    t.contains(tostring(err), "cannot install over directory")
    assert_old(prefix)
    t.ok(util.is_dir(util.join(prefix, "lib/new.lua")), "user directory preserved")
    no_temp(prefix)
  end)

  t.it("finishes a crash after the manifest commit and removes orphans", function()
    local prefix = fixture("crash-committed")
    installer.install(prefix, MANIFEST, stage_builder(V1))
    util.write_file(util.join(prefix, "user.txt"), "user\n")
    local ok, err = pcall(installer.install, prefix, MANIFEST, stage_builder(V2),
      { crash_at = "committed" })
    t.not_ok(ok)
    t.ok(type(err) == "table" and err.simulated)
    t.eq(installer.recover(prefix, MANIFEST), "cleaned_committed")
    t.eq(read(util.join(prefix, "bin/tool")), "new tool\n")
    t.not_ok(util.exists(util.join(prefix, "lib/a.lua")), "orphan removed on recovery")
    t.eq(read(util.join(prefix, "user.txt")), "user\n")
    no_temp(prefix)
    t.ok(util.exists(util.join(prefix, MANIFEST)), "new manifest remains")
  end)

  t.it("rolls back a crash during uninstall and restores files and manifest", function()
    local prefix = fixture("crash-uninstall-moving")
    installer.install(prefix, MANIFEST, stage_builder(V1))
    util.write_file(util.join(prefix, "user.txt"), "user\n")
    local ok, err = pcall(installer.uninstall, prefix, MANIFEST,
      { crash_at = "uninstall_moving" })
    t.not_ok(ok)
    t.ok(type(err) == "table" and err.simulated)
    t.eq(installer.recover(prefix, MANIFEST), "rolled_back_uninstall_moving")
    assert_old(prefix)
    no_temp(prefix)
    t.eq(installer.uninstall(prefix, MANIFEST), 3)
  end)

  t.it("completes a committed uninstall after a crash and prunes directories", function()
    local prefix = fixture("crash-uninstall-committed")
    installer.install(prefix, MANIFEST, stage_builder(V1))
    util.write_file(util.join(prefix, "user.txt"), "user\n")
    local ok, err = pcall(installer.uninstall, prefix, MANIFEST,
      { crash_at = "uninstall_committed" })
    t.not_ok(ok)
    t.ok(type(err) == "table" and err.simulated)
    -- Installed files are already moved aside, the manifest is gone; recovery
    -- completes deletion and pruning.
    t.eq(installer.recover(prefix, MANIFEST), "completed_uninstall")
    t.not_ok(util.exists(util.join(prefix, "bin/tool")))
    t.not_ok(util.exists(util.join(prefix, MANIFEST)))
    t.eq(read(util.join(prefix, "user.txt")), "user\n")
    t.not_ok(util.exists(util.join(prefix, "bin")))
    t.not_ok(util.exists(util.join(prefix, "lib")))
    t.not_ok(util.exists(util.join(prefix, "share")))
    no_temp(prefix)
  end)

  t.it("recovers when a manifest is unsafe before touching files", function()
    local prefix = fixture("unsafe")
    installer.install(prefix, MANIFEST, stage_builder(V1))
    util.write_file(util.join(prefix, "user.txt"), "user\n")
    util.write_file(util.join(prefix, MANIFEST), "bin/tool\n../outside\n")
    local ok = pcall(installer.install, prefix, MANIFEST, stage_builder(V2))
    t.not_ok(ok, "unsafe manifest must abort")
    t.eq(read(util.join(prefix, "user.txt")), "user\n")
    t.eq(read(util.join(prefix, "bin/tool")), "old tool\n")
    no_temp(prefix)
  end)
end)
