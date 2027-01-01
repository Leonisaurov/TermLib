-- Separate compilation and the incremental object cache (G3.3).
--
-- A three-module project is built with a cc wrapper that logs every
-- invocation, so the test counts exactly how many compilations and links
-- each build performs:
--   * first build compiles the runtime, every module and links;
--   * an unchanged rebuild is served by the whole-artifact cache;
--   * changing one module recompiles only that module and relinks;
--   * changing the runtime recompiles the runtime objects, not the units;
--   * changing the toolchain (cc path) invalidates every object;
--   * a corrupt cached artifact is detected and rebuilt, never used;
--   * two clean builds of the same project are byte-identical.
local H = require("harness")
local T = require("support")
local driver = require("luanc.driver")
local cache = require("luanc.cache")
local emit = require("luanc.backend.c.emit")

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."

local function fresh_dir(tag)
  local base = os.getenv("TMPDIR") or "/tmp"
  local dir = string.format("%s/luanc-inc-%s-%d-%d", base:gsub("/$", ""), tag,
    os.time(), math.random(1, 1000000))
  assert(T.run("mkdir -p " .. T.shquote(dir)), "cannot create " .. dir)
  return dir
end

local function write_cc(path, log, identity, reports_identity, marker)
  identity = identity or "version-one"
  marker = marker or "stable"
  local probe = reports_identity == false and
    "if [ \"$1\" = --version ] || [ \"$1\" = -dumpmachine ]; then exit 1; fi\n" or
    ("if [ \"$1\" = --version ]; then echo testcc-" .. identity .. "; exit 0; fi\n" ..
     "if [ \"$1\" = -dumpmachine ]; then echo x86_64-test; exit 0; fi\n")
  T.writefile(path, "#!/bin/sh\n# wrapper-marker: " .. marker .. "\n" .. probe ..
    "echo \"$@\" >> " .. T.shquote(log) .. "\nexec cc \"$@\"\n")
  assert(T.run("chmod +x " .. T.shquote(path)))
end

local function count_lines(path)
  local data = T.readfile(path) or ""
  return select(2, data:gsub("\n", ""))
end

H.test("incremental: separate compilation reuses objects", function()
  local work = fresh_dir("inc")
  local olddir, oldruntime = cache.dir, emit.runtime_dir
  local ok, err = pcall(function()
    -- isolated cache directory (the cache module reads it through dir())
    cache.dir = function() return work .. "/cache" end

    -- project sources
    T.writefile(work .. "/main.lua",
      'local a = require("a")\nlocal b = require("b")\nprint(a.value, b.value, a.double(21))\n')
    T.writefile(work .. "/a.lua",
      'local M = { value = "A" }\nfunction M.double(x) return x * 2 end\nreturn M\n')
    T.writefile(work .. "/b.lua",
      'return { value = require("a").value .. "B" }\n')
    T.writefile(work .. "/luanc.project.lua",
      'return { name = "inc", main = "main.lua", output = "inc" }\n')

    -- a copy of the runtime so the runtime-invalidation case can change it
    -- without touching the repository
    local runtime = work .. "/runtime"
    assert(T.run("cp -r " .. T.shquote(oldruntime) .. " " .. T.shquote(runtime)))
    emit.runtime_dir = runtime

    local log = work .. "/cc.log"
    local cc1, cc2 = work .. "/cc1", work .. "/cc2"
    write_cc(cc1, log)
    write_cc(cc2, log)

    local function build(cc)
      T.writefile(log, "")
      local result = driver.compile_manifest(work .. "/luanc.project.lua", {
        loader = loadstring or load,
        cc = cc,
        output = work .. "/inc",
      })
      return count_lines(log), result
    end

    local n1 = build(cc1)
    H.eq(n1, 8, "first build: 4 runtime objects + 3 units + link")

    local n2, r2 = build(cc1)
    H.eq(n2, 0, "unchanged rebuild is a whole-artifact cache hit")
    H.ok(r2.cached, "unchanged rebuild reports cached")

    -- one module changes: only its object and the link
    T.writefile(work .. "/b.lua", 'return { value = require("a").value .. "BB" }\n')
    local n3 = build(cc1)
    H.eq(n3, 2, "one changed module: compile it + link")

    -- the runtime changes: runtime objects recompile, units stay cached
    local f = assert(io.open(runtime .. "/luanc_lib.c", "a"))
    f:write("\n/* incremental test */\n")
    f:close()
    local n4 = build(cc1)
    H.eq(n4, 5, "runtime change: 4 runtime objects + link")

    -- different toolchain path: every object is invalidated
    local n5 = build(cc2)
    H.eq(n5, 8, "toolchain change invalidates every object")

    -- replacing a compiler at the same path must also invalidate both the
    -- whole executable and every object. This models an in-place toolchain
    -- upgrade without requiring a second real compiler installation.
    write_cc(cc2, log, "version-two")
    local n5b = build(cc2)
    H.eq(n5b, 8, "same-path compiler version change invalidates every object")
    local n5c, r5c = build(cc2)
    H.eq(n5c, 0, "same-path compiler identity is reusable when unchanged")
    H.ok(r5c.cached, "same-path unchanged compiler reports cached")

    -- Keep the wrapper's reported version and target fixed while changing
    -- its bytes. The executable-content digest must still invalidate caches.
    write_cc(cc2, log, "version-two", true, "different-wrapper-bytes")
    local n5c2 = build(cc2)
    H.eq(n5c2, 8, "same-version wrapper content change invalidates every object")
    local n5c3, r5c3 = build(cc2)
    H.eq(n5c3, 0, "same-version unchanged wrapper content is reusable")
    H.ok(r5c3.cached, "same-version unchanged wrapper content reports cached")

    -- If a wrapper cannot report both fields, disable persistent caching
    -- rather than trusting a same-path fallback identity.
    local cc3 = work .. "/cc3"
    write_cc(cc3, log, nil, false)
    local n5d, r5d = build(cc3)
    H.eq(n5d, 8, "unreported compiler identity disables persistent caching")
    H.ok(not r5d.cached, "unreported compiler identity is not a cache hit")
    local n5e, r5e = build(cc3)
    H.eq(n5e, 8, "unreported compiler identity recompiles on repeat")
    H.ok(not r5e.cached, "unreported compiler identity remains uncached")

    -- corrupt every cached artifact: they must be rejected and rebuilt
    local p = io.popen("ls " .. T.shquote(work .. "/cache") .. "/*.bin 2>/dev/null")
    local bins = {}
    if p then for line in p:lines() do bins[#bins + 1] = line end; p:close() end
    H.ok(#bins > 0, "cache has artifacts")
    for _, bin in ipairs(bins) do T.writefile(bin, "corrupt") end
    local n6, r6 = build(cc2)
    H.eq(n6, 8, "corrupt artifacts are rejected and rebuilt")
    H.ok(not r6.cached, "corrupt artifact is not reported as a cache hit")

    -- reproducibility: two clean builds are byte identical
    assert(T.run("rm -rf " .. T.shquote(work .. "/cache")))
    local _, r7 = build(cc2)
    local first = T.readfile(r7.path)
    assert(T.run("rm -rf " .. T.shquote(work .. "/cache") .. " " .. T.shquote(r7.path)))
    local _, r8 = build(cc2)
    local second = T.readfile(r8.path)
    H.ok(first ~= nil and first == second, "clean rebuilds are byte identical")

    -- and the executable works
    local code, out = T.capture(T.shquote(r8.path), work .. "/run.out", work .. "/run.err", work .. "/run.code")
    H.eq(code, "0", "executable exit code")
    H.eq(out, "A\tABB\t42\n", "executable output")
  end)
  cache.dir = olddir
  emit.runtime_dir = oldruntime
  T.run("rm -rf " .. T.shquote(work))
  if not ok then error(err, 0) end
end)
