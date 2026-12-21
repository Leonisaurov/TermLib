-- Tests for the content-addressed object cache (luamake/objcache.lua) and
-- its integration in the build engine.
local t = require("harness")
local util = require("luamake.util")
local Project = require("luamake.project")
local build = require("luamake.build")
local objcache = require("luamake.objcache")

local ROOT = t.root or "."
local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())

local function fixture(name)
  return util.join(ROOT, "build/tests/objcache/run-" .. RUN_ID, name)
end

local function write(root, rel, content)
  util.write_file(util.join(root, rel), content)
end

local function new_cache(name, opts)
  opts = opts or {}
  local cache = objcache.new{
    root = fixture(name),
    verify = opts.verify or "fast",
    budget = opts.budget or 0,
    enabled = opts.enabled,
    readonly = opts.readonly,
  }
  util.remove_all(fixture(name), ROOT)
  return cache
end

t.describe("objcache / identity", function()
  t.it("is stable for the same material and changes with any part", function()
    local cache = new_cache("identity")
    local id = cache:identity({ "cc=gcc", "flag=-O2", "content=abc" })
    t.eq(id, cache:identity({ "cc=gcc", "flag=-O2", "content=abc" }))
    t.eq(#id, 64)
    t.ok(id:match("^[0-9a-f]+$"), "hex digest")
    t.ok(id ~= cache:identity({ "cc=gcc", "flag=-O3", "content=abc" }), "flag changes identity")
    t.ok(id ~= cache:identity({ "cc=gcc", "content=abc", "flag=-O2" }), "order is significant")
    t.ok(id ~= cache:identity({ "cc=gcc", "flag=-O2" }), "missing part changes identity")
  end)
end)

t.describe("objcache / store and restore", function()
  t.it("roundtrips an object and its depfile", function()
    local cache = new_cache("roundtrip")
    local obj = fixture("roundtrip/out.o")
    local dep = fixture("roundtrip/out.o.d")
    write(fixture("roundtrip"), "out.o", "OBJECT-BYTES")
    write(fixture("roundtrip"), "out.o.d", "out.o: src.c header.h\n")
    local id = cache:identity({ "case=roundtrip" })
    t.ok(cache:store(id, obj, dep, { source = "src.c" }))
    t.ok(cache:lookup(id, true))
    os.remove(obj)
    os.remove(dep)
    t.ok(cache:restore(id, obj, dep), "restore")
    t.eq(util.read_file(obj), "OBJECT-BYTES")
    t.eq(util.read_file(dep), "out.o: src.c header.h\n")
    t.eq(cache.stats.hits, 2)
    t.eq(cache.stats.stores, 1)
  end)

  t.it("does not store without the object", function()
    local cache = new_cache("noobj")
    t.not_ok(cache:store(cache:identity({ "x" }), fixture("noobj/missing.o"), nil))
  end)

  t.it("an existing entry is immutable", function()
    local cache = new_cache("immutable")
    local obj = fixture("immutable/out.o")
    write(fixture("immutable"), "out.o", "FIRST")
    local id = cache:identity({ "case=immutable" })
    t.ok(cache:store(id, obj, nil))
    write(fixture("immutable"), "out.o", "SECOND")
    t.not_ok(cache:store(id, obj, nil), "second store is a no-op")
    local restored = fixture("immutable/restored.o")
    t.ok(cache:restore(id, restored, nil))
    t.eq(util.read_file(restored), "FIRST")
  end)
end)

t.describe("objcache / adversarial entries", function()
  local function stored_entry(name)
    local cache = new_cache(name)
    local obj = fixture(name .. "/out.o")
    local dep = fixture(name .. "/out.o.d")
    write(fixture(name), "out.o", "GOOD-OBJECT")
    write(fixture(name), "out.o.d", "out.o: a.h\n")
    local id = cache:identity({ "case=" .. name })
    t.ok(cache:store(id, obj, dep))
    return cache, id, cache:entry_dir(id)
  end

  t.it("rejects a truncated object", function()
    local cache, id, dir = stored_entry("truncated")
    util.write_file(util.join(dir, "data"), "GOOD")
    t.not_ok(cache:lookup(id), "truncated object")
    t.ok(cache.stats.rejected > 0)
  end)

  t.it("rejects a corrupted object of the same size", function()
    local cache, id, dir = stored_entry("corrupt")
    util.write_file(util.join(dir, "data"), "EVIL-OBJECT")
    t.not_ok(cache:lookup(id), "corrupt object")
    t.eq(cache.stats.rejected, 1)
  end)

  t.it("rejects a swapped identity in the metadata", function()
    local cache, id, dir = stored_entry("swapped")
    local meta = cache:read_meta(dir)
    meta.identity = cache:identity({ "case=other" })
    util.write_file(util.join(dir, "meta"), objcache.encode_meta(meta))
    t.not_ok(cache:lookup(id))
  end)

  t.it("rejects an entry without metadata", function()
    local cache, id, dir = stored_entry("nometa")
    os.remove(util.join(dir, "meta"))
    t.not_ok(cache:lookup(id))
  end)

  t.it("rejects a missing depfile when one is required", function()
    local cache, id, dir = stored_entry("nodep")
    t.ok(cache:lookup(id), "the object alone is valid")
    os.remove(util.join(dir, "dep"))
    t.not_ok(cache:lookup(id, true))
    t.ok(cache:lookup(id), "a rejected request never deletes the object")
  end)

  t.it("a store replaces a corrupt entry", function()
    local cache, id, dir = stored_entry("replace")
    util.write_file(util.join(dir, "data"), "CORRUPTED")
    t.not_ok(cache:lookup(id), "corrupt entry rejected")
    local obj = fixture("replace/out.o")
    write(fixture("replace"), "out.o", "RECOVERED")
    t.ok(cache:store(id, obj, nil), "the good entry is published")
    local restored = fixture("replace/restored.o")
    t.ok(cache:restore(id, restored, nil))
    t.eq(util.read_file(restored), "RECOVERED")
  end)

  t.it("a store replaces an entry whose depfile is missing", function()
    local cache, id, dir = stored_entry("replace-dep")
    os.remove(util.join(dir, "dep"))
    t.not_ok(cache:lookup(id, true), "the entry is incomplete for a depfile request")
    local obj = fixture("replace-dep/out.o")
    local dep = fixture("replace-dep/out.o.d")
    write(fixture("replace-dep"), "out.o", "OBJECT-2")
    write(fixture("replace-dep"), "out.o.d", "out.o: b.h\n")
    t.ok(cache:store(id, obj, dep), "the incomplete entry is replaced")
    t.ok(cache:lookup(id, true))
  end)

  t.it("metadata is parsed as data, never executed", function()
    local meta = objcache.decode_meta("version 1\nidentity abc\nsource os.exit(1)\n")
    t.eq(meta.version, 1)
    t.eq(meta.source, "os.exit(1)")
    t.eq(objcache.decode_meta("return { os.exit(1) }"), nil)
    -- a cache entry whose metadata contains Lua code stays inert
    local cache, id, dir = stored_entry("inert")
    util.write_file(util.join(dir, "meta"),
      "version 1\nidentity " .. id .. "\nartifact-size 11\nartifact-fast 00000000\n")
    t.not_ok(cache:lookup(id))
  end)

  t.it("sha256 verification catches a forged rolling hash", function()
    local cache, id, dir = stored_entry("sha")
    util.write_file(util.join(dir, "data"), "EVIL-OBJECT")
    local meta = cache:read_meta(dir)
    meta["artifact-size"] = #"EVIL-OBJECT"
    meta["artifact-fast"] = require("luamake.cache").hash("EVIL-OBJECT")
    util.write_file(util.join(dir, "meta"), objcache.encode_meta(meta))
    t.ok(cache:lookup(id), "fast mode only detects accidental corruption")
    local strict = objcache.new{ root = cache.root, verify = "sha256" }
    t.not_ok(strict:lookup(id), "sha256 mode rejects the tampered object")
  end)
end)

t.describe("objcache / policy", function()
  t.it("disabled means no reads and no writes", function()
    local cache = new_cache("disabled", { enabled = false })
    local obj = fixture("disabled/out.o")
    write(fixture("disabled"), "out.o", "DATA")
    local id = cache:identity({ "case=disabled" })
    t.not_ok(cache:store(id, obj, nil))
    t.not_ok(cache:lookup(id))
    t.eq(#cache:entries(), 0)
  end)

  t.it("readonly reads entries but never writes", function()
    local cache = new_cache("readonly")
    local obj = fixture("readonly/out.o")
    write(fixture("readonly"), "out.o", "DATA")
    local id = cache:identity({ "case=readonly" })
    t.ok(cache:store(id, obj, nil))
    local ro = objcache.new{ root = cache.root, readonly = true }
    t.ok(ro:lookup(id))
    t.not_ok(ro:store(cache:identity({ "case=readonly2" }), obj, nil))
  end)

  t.it("concurrent writers publish one complete entry", function()
    local root = fixture("concurrent")
    util.remove_all(root, ROOT)
    local a = objcache.new{ root = root }
    local b = objcache.new{ root = root }
    local obj = fixture("concurrent/out.o")
    write(fixture("concurrent"), "out.o", "CONCURRENT")
    local id = a:identity({ "case=concurrent" })
    t.ok(a:store(id, obj, nil))
    t.not_ok(b:store(id, obj, nil), "the loser discards its copy")
    t.ok(a:lookup(id), "the published entry is complete")
    t.eq(#a:entries(), 1)
  end)

  t.it("the budget prunes the least recently used entries", function()
    local cache = new_cache("budget", { budget = 20 })
    local obj = fixture("budget/out.o")
    write(fixture("budget"), "out.o", "0123456789ABCDEF") -- 16 bytes
    for i = 1, 3 do
      local id = cache:identity({ "case=budget-" .. i })
      t.ok(cache:store(id, obj, nil))
      local dir = cache:entry_dir(id)
      local meta = cache:read_meta(dir)
      meta.accessed = 1000 + i
      util.write_file(util.join(dir, "meta"), objcache.encode_meta(meta))
    end
    t.eq(cache:size(), 48)
    local removed, freed = cache:enforce_budget()
    t.eq(removed, 2)
    t.eq(freed, 32)
    t.ok(cache:lookup(cache:identity({ "case=budget-3" })), "newest entry survives")
    t.not_ok(cache:lookup(cache:identity({ "case=budget-1" })), "oldest entry is gone")
  end)
end)

-- ---------------------------------------------------------------------------
-- build integration
-- ---------------------------------------------------------------------------

local XMAKE = [[
set_project("objapp")
set_version("1.0")
target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_files("src/extra.c")
    add_files("src/value.c")
    add_includedirs("src")
    set_outputdir("build/bin")
]]

local function make_project(name, script)
  local root = fixture("proj-" .. name)
  util.remove_all(root, ROOT)
  write(root, "xmake.lua", script or XMAKE)
  write(root, "src/value.h", "#ifndef VALUE_H\n#define VALUE_H\nint value(void);\n#endif\n")
  write(root, "src/value.c", "#include \"value.h\"\nint value(void) { return 42; }\n")
  write(root, "src/extra.c", "int extra(void) { return 1; }\n")
  write(root, "src/main.c", "#include <stdio.h>\n#include \"value.h\"\nint extra(void);\nint main(void) { printf(\"%d\\n\", value() + extra()); return 0; }\n")
  require("luamake.glob").invalidate()
  return root
end

local DEBUG_XMAKE = XMAKE:gsub("set_outputdir", "set_symbols(\"debug\")\n    set_outputdir")

local function build_project(root, cache, extra)
  local project = Project.new(root, "xmake.lua"):load()
  local opts = { jobs = 2, objcache_instance = cache }
  for key, value in pairs(extra or {}) do opts[key] = value end
  build.build(project, { project:get("app") }, opts)
  return project
end

local function clean_outputs(root)
  util.remove_all(util.join(root, "build"), root)
  util.remove_all(util.join(root, "bin"), root)
  os.remove(util.join(root, ".luamake/cache.lua"))
end

t.describe("objcache / build integration", function()
  t.it("a second cache reuses objects through the remote", function()
    local root = make_project("remote-reuse")
    local remote_dir = fixture("remote-dir")
    util.remove_all(remote_dir, ROOT)
    local remote = require("luamake.remote")
    local cache_a = objcache.new{
      root = fixture("cache-remote-a"),
      remote = remote.new{ base = remote_dir },
    }
    util.remove_all(fixture("cache-remote-a"), ROOT)
    build_project(root, cache_a)
    t.ok(cache_a.remote.stats.puts > 0, "nothing was published to the remote")
    clean_outputs(root)
    -- A different cache root, the same remote: the index and the entries
    -- must come from the remote.
    local cache_b = objcache.new{
      root = fixture("cache-remote-b"),
      remote = remote.new{ base = remote_dir },
    }
    util.remove_all(fixture("cache-remote-b"), ROOT)
    build_project(root, cache_b)
    t.ok(cache_b.remote.stats.hits > 0, "nothing was fetched from the remote")
    t.ok(cache_b.stats.hits > 0, "no object was reused from the fetched entries")
    t.eq(util.trim(util.exec_capture("cd " .. util.shell_quote(root) .. " && ./build/bin/app") or ""), "43")
  end)

  t.it("reuses objects after the outputs and the incremental cache are gone", function()
    local root = make_project("reuse")
    local cache = new_cache("cache-reuse")
    build_project(root, cache)
    t.eq(#cache:entries(), 3)
    t.eq(cache.stats.hits, 0)
    clean_outputs(root)
    build_project(root, cache)
    t.eq(cache.stats.hits, 3)
    t.ok(util.exists(util.join(root, "build/bin/app")), "binary linked")
    local out = util.exec_capture("cd " .. util.shell_quote(root) .. " && ./build/bin/app")
    t.eq(util.trim(out or ""), "43")
  end)

  t.it("misses when a header changes and stores the new object", function()
    local root = make_project("header")
    local cache = new_cache("cache-header")
    build_project(root, cache)
    local before = #cache:entries()
    write(root, "src/value.h", "#ifndef VALUE_H\n#define VALUE_H\nint value(void);\nint extra(void);\n#endif\n")
    clean_outputs(root)
    build_project(root, cache)
    t.ok(#cache:entries() > before, "a new entry for the new header closure")
    t.eq(cache.stats.hits, 1, "only extra.c is reused; main.c includes value.h")
  end)

  t.it("misses when the flags change", function()
    local root = make_project("flags")
    local cache = new_cache("cache-flags")
    build_project(root, cache)
    local before = #cache:entries()
    clean_outputs(root)
    local project = Project.new(root, "xmake.lua"):load()
    project:get("app"):add_cflags("-DVALUE=1")
    build.build(project, { project:get("app") }, { jobs = 2, objcache_instance = cache })
    t.eq(cache.stats.hits, 0)
    t.ok(#cache:entries() > before, "objects compiled with different flags are distinct")
  end)

  t.it("a corrupted entry is rejected and the object rebuilt", function()
    local root = make_project("corrupt-build")
    local cache = new_cache("cache-corrupt")
    build_project(root, cache)
    local id = cache:entries()[1].identity
    util.write_file(util.join(cache:entry_dir(id), "data"), "NOT AN OBJECT")
    clean_outputs(root)
    build_project(root, cache)
    t.ok(cache.stats.rejected >= 1, "corrupt entry rejected")
    t.ok(util.exists(util.join(root, "build/bin/app")), "binary rebuilt")
    local out = util.exec_capture("cd " .. util.shell_quote(root) .. " && ./build/bin/app")
    t.eq(util.trim(out or ""), "43")
  end)

  t.it("misses when the compiler changes", function()
    local root = make_project("compiler")
    local cache = new_cache("cache-compiler")
    build_project(root, cache)
    local before = #cache:entries()
    clean_outputs(root)
    -- a wrapper with the same behavior but a different compiler identity
    local wrapper = util.absolute(util.join(root, "cc-wrapper.sh"))
    write(root, "cc-wrapper.sh", t.shell_shebang() .. "\nexec gcc \"$@\"\n")
    util.chmod_x(wrapper)
    local project = Project.new(root, "xmake.lua"):load()
    project:get("app"):set_toolchains({ cc = wrapper, ar = "ar" })
    build.build(project, { project:get("app") }, { jobs = 2, objcache_instance = cache })
    t.eq(cache.stats.hits, 0, "objects from another compiler identity are not reused")
    t.ok(#cache:entries() > before, "the wrapper produced its own entries")
  end)

  t.it("misses when the source changes", function()
    local root = make_project("source")
    local cache = new_cache("cache-source")
    build_project(root, cache)
    clean_outputs(root)
    write(root, "src/extra.c", "int extra(void) { return 2; }\n")
    build_project(root, cache)
    t.eq(cache.stats.hits, 2, "only the two unchanged sources are reused")
  end)

  t.it("without the cache nothing is stored and nothing is reused", function()
    local root = make_project("nocache")
    local cache = new_cache("cache-off", { enabled = false })
    build_project(root, cache)
    t.eq(#cache:entries(), 0)
    t.eq(cache.stats.hits, 0)
  end)
end)

t.describe("objcache / identity inputs", function()
  t.it("parses escaped spaces and dollars in depfiles", function()
    local deps = build.parse_depfile(
      "out.o: src/a.c my\\ header.h dir/with\\ space/x.h price$$.h\n")
    t.eq(#deps, 4)
    t.eq(deps[1], "src/a.c")
    t.eq(deps[2], "my header.h")
    t.eq(deps[3], "dir/with space/x.h")
    t.eq(deps[4], "price$.h")
  end)

  t.it("the 128-bit digest is stable, 32 hex chars and lane-sensitive", function()
    local fast = require("luamake.cache")
    t.eq(#fast.digest128("hello"), 32)
    -- fixed value: the integer (5.3+) and double (5.1/5.2/LuaJIT) paths must
    -- agree exactly
    t.eq(fast.digest128("hello"), "ea1b7a4d5ec05dd3a3382010905ef3ee")
    t.eq(fast.digest128("hello"), fast.digest128("hello"))
    t.ok(fast.digest128("hello") ~= fast.digest128("hellp"))
    t.ok(fast.digest128("hello") ~= fast.hash("hello"))
  end)

  t.it("sha256 mode rejects an entry without an integrity digest", function()
    local cache, id, dir = new_cache("nodigest"), nil, nil
    local obj = fixture("nodigest/out.o")
    write(fixture("nodigest"), "out.o", "DIGESTED")
    id = cache:identity({ "case=nodigest" })
    t.ok(cache:store(id, obj, nil))
    dir = cache:entry_dir(id)
    local meta = cache:read_meta(dir)
    meta["artifact-sha256"] = nil
    util.write_file(util.join(dir, "meta"), objcache.encode_meta(meta))
    t.not_ok(objcache.new{ root = cache.root, verify = "sha256" }:lookup(id))
  end)
end)

t.describe("objcache / portable keys", function()
  t.it("reuses objects across independent checkouts", function()
    local a = make_project("port-a")
    local b = make_project("port-b")
    local cache = new_cache("cache-port")
    build_project(a, cache, { objcache_portable = true })
    t.eq(cache.stats.hits, 0)
    build_project(b, cache, { objcache_portable = true })
    t.eq(cache.stats.hits, 3, "every object is reused in the second checkout")
    t.eq(#cache:entries(), 3, "no duplicate entries for the same action")
    local out = util.exec_capture("cd " .. util.shell_quote(b) .. " && ./build/bin/app")
    t.eq(util.trim(out or ""), "43")
  end)

  t.it("the default key keeps debug builds checkout-specific", function()
    local a = make_project("cons-a", DEBUG_XMAKE)
    local b = make_project("cons-b", DEBUG_XMAKE)
    local cache = new_cache("cache-cons")
    build_project(a, cache)
    build_project(b, cache)
    t.eq(cache.stats.hits, 0, "the working directory stays in a debug identity")
  end)

  t.it("normalizes absolute include directories under the root", function()
    local function make_abs_project(name)
      local root = fixture("proj-" .. name)
      util.remove_all(root, ROOT)
      write(root, "xmake.lua", "target(\"app\")\n    set_kind(\"binary\")\n"
        .. "    add_files(\"src/main.c\")\n"
        .. "    add_includedirs(" .. string.format("%q", util.absolute(util.join(root, "inc"))) .. ")\n"
        .. "    set_outputdir(\"build/bin\")\n")
      write(root, "src/main.c", "#include <value.h>\n#include <stdio.h>\nint main(void) { printf(\"%d\\n\", VALUE); return 0; }\n")
      write(root, "inc/value.h", "#define VALUE 7\n")
      require("luamake.glob").invalidate()
      return root
    end
    local a = make_abs_project("abs-a")
    local b = make_abs_project("abs-b")
    local cache = new_cache("cache-abs")
    build_project(a, cache, { objcache_portable = true })
    build_project(b, cache, { objcache_portable = true })
    t.eq(cache.stats.hits, 1, "the absolute -I path is normalized to the same token")
  end)

  t.it("debug objects do not embed the checkout path", function()
    local a = make_project("dbg-a", DEBUG_XMAKE)
    local b = make_project("dbg-b", DEBUG_XMAKE)
    local cache = new_cache("cache-dbg")
    local project_a = build_project(a, cache, { objcache_portable = true })
    local object_rel = project_a:get("app"):objectfile("src/main.c")
    local object_a = util.read_file(util.join(a, object_rel))
    -- a fresh compile in the second checkout (empty cache) must produce the
    -- same debug object bytes, then the populated cache must serve it
    local empty = new_cache("cache-dbg-empty")
    local project_b = build_project(b, empty, { objcache_portable = true })
    t.eq(empty.stats.hits, 0, "the empty cache compiles")
    local object_b = util.read_file(util.join(b, project_b:get("app"):objectfile("src/main.c")))
    t.eq(object_a, object_b, "prefix maps strip the checkout path from DWARF and __FILE__")
    clean_outputs(b)
    build_project(b, cache, { objcache_portable = true })
    t.eq(cache.stats.hits, 3)
  end)

  t.it("a changed header still misses in portable mode", function()
    local a = make_project("port-hdr-a")
    local b = make_project("port-hdr-b")
    local cache = new_cache("cache-port-hdr")
    build_project(a, cache, { objcache_portable = true })
    write(b, "src/value.h", "#ifndef VALUE_H\n#define VALUE_H\nint value(void);\nint extra(void);\n#endif\n")
    build_project(b, cache, { objcache_portable = true })
    t.eq(cache.stats.hits, 1, "only extra.c does not include value.h")
  end)

  t.it("a compiler wrapper never shares the wrapped compiler's artifacts", function()
    local root = make_project("port-wrapper")
    local cache = new_cache("cache-port-wrapper")
    build_project(root, cache, { objcache_portable = true })
    local wrapper = util.absolute(util.join(root, "cc-wrapper.sh"))
    write(root, "cc-wrapper.sh", t.shell_shebang() .. "\nexec gcc \"$@\"\n")
    util.chmod_x(wrapper)
    clean_outputs(root)
    local project = Project.new(root, "xmake.lua"):load()
    project:get("app"):set_toolchains({ cc = wrapper, ar = "ar" })
    build.build(project, { project:get("app") },
      { jobs = 2, objcache_instance = cache, objcache_portable = true })
    t.eq(cache.stats.hits, 0, "the resolved compiler name is part of the identity")
  end)
end)

t.describe("objcache / shadowing headers", function()
  t.it("a new header earlier in the include path is not a false hit", function()
    local root = fixture("proj-shadow")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_includedirs("inc1", "inc2")
    set_outputdir("build/bin")
]])
    write(root, "src/main.c",
      "#include <stdio.h>\n#include \"value.h\"\nint main(void) { printf(\"%d\\n\", VALUE); return 0; }\n")
    -- only inc2 has the header at first
    write(root, "inc2/value.h", "#define VALUE 2\n")
    require("luamake.glob").invalidate()
    local cache = new_cache("cache-shadow")
    build_project(root, cache)
    local function output()
      return util.trim(util.exec_capture(
        "cd " .. util.shell_quote(root) .. " && ./build/bin/app") or "")
    end
    t.eq(output(), "2")
    clean_outputs(root)
    -- a new header shadows inc2/value.h: the stored depfile would still list
    -- the old one and its content did not change
    write(root, "inc1/value.h", "#define VALUE 1\n")
    require("luamake.glob").invalidate()
    build_project(root, cache)
    t.eq(output(), "1", "the shadowing header was recompiled")
  end)
end)
