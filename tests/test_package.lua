-- Tests for SHA-256, semver and the package manager.
local t = require("harness")
local util = require("luamake.util")
local sha256 = require("luamake.sha256")
local semver = require("luamake.semver")
local package = require("luamake.package")
local pkgdef = require("luamake.pkgdef")
local Project = require("luamake.project")
local build = require("luamake.build")

local ROOT = t.root or "."
-- Unique per process so parallel interpreter runs never share fixtures.
local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())

local function fixture(name)
  return util.join(ROOT, "build/tests/packages/run-" .. RUN_ID, name)
end

t.describe("sha256", function()
  local vectors = {
    { "", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" },
    { "abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" },
    { "The quick brown fox jumps over the lazy dog",
      "d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592" },
  }

  t.it("matches the standard vectors", function()
    for _, vector in ipairs(vectors) do
      t.eq(sha256.sha256(vector[1]), vector[2], "input: " .. vector[1])
    end
  end)

  t.it("matches the vectors with the arithmetic fallback", function()
    local fallback = sha256._make(sha256.arithmetic_primitives)
    for _, vector in ipairs(vectors) do
      t.eq(fallback(vector[1]), vector[2], "input: " .. vector[1])
    end
  end)

  t.it("agrees on a multi-block message in both implementations", function()
    local message = {}
    for i = 1, 3000 do message[#message + 1] = string.char((i * 37) % 256) end
    message = table.concat(message)
    local fallback = sha256._make(sha256.arithmetic_primitives)
    t.eq(sha256.sha256(message), fallback(message))
  end)

  t.it("hashes files", function()
    local path = fixture("hash.txt")
    util.write_file(path, "abc")
    t.eq(sha256.sha256_file(path), vectors[2][2])
    os.remove(path)
  end)
end)

t.describe("semver", function()
  t.it("parses versions", function()
    local v = semver.parse("1.2.3-beta.1+build")
    t.eq(v.major, 1)
    t.eq(v.minor, 2)
    t.eq(v.patch, 3)
    t.eq(v.prerelease, "beta.1")
    t.eq(semver.parse("v2.0").major, 2)
    t.eq(semver.parse("nope"), nil)
  end)

  t.it("orders versions", function()
    t.eq(semver.compare("1.0.0", "1.0.1"), -1)
    t.eq(semver.compare("1.10.0", "1.9.0"), 1)
    t.eq(semver.compare("2.0.0", "2.0.0"), 0)
    t.eq(semver.compare("1.0.0-alpha", "1.0.0"), -1)
    t.eq(semver.compare("1.0.0-alpha.1", "1.0.0-alpha.2"), -1)
  end)

  t.it("matches constraints", function()
    t.ok(semver.satisfies("1.2.3", "1.2.3"))
    t.ok(semver.satisfies("1.5.0", ">=1.0 <2.0"))
    t.not_ok(semver.satisfies("2.0.0", ">=1.0 <2.0"))
    t.ok(semver.satisfies("1.9.9", "^1.2.0"))
    t.not_ok(semver.satisfies("2.0.0", "^1.2.0"))
    t.ok(semver.satisfies("1.2.9", "~1.2.0"))
    t.not_ok(semver.satisfies("1.3.0", "~1.2.0"))
    t.ok(semver.satisfies("1.2.7", "1.2.x"))
    t.ok(semver.satisfies("3.0.0", "1.0 || 3.0"))
    t.ok(semver.satisfies("9.9.9", "*"))
    -- Missing components are wildcards (Xmake): "5.4" is any 5.4.x.
    t.ok(semver.satisfies("5.4.8", "5.4"))
    t.not_ok(semver.satisfies("5.5.1", "5.4"))
    t.ok(semver.satisfies("5.5.1", "5"))
    t.not_ok(semver.satisfies("5.4.8", "5.5"))
    -- Non-semver version tags (git branches like "dev") match literally and
    -- never raise "invalid version".
    t.ok(semver.satisfies("dev", "dev"))
    t.ok(semver.satisfies("dev", "=dev"))
    t.not_ok(semver.satisfies("dev", "1.0.0"))
    t.not_ok(semver.satisfies("1.0.0", "dev"))
    t.not_ok(semver.satisfies("dev", ">=1.0"))
  end)

  t.it("picks the max satisfying version", function()
    t.eq(semver.max_satisfying({ "1.0.0", "1.2.0", "2.0.0", "1.3.1" }, "^1.0"), "1.3.1")
    t.eq(semver.max_satisfying({ "1.0.0" }, "^2.0"), nil)
  end)
end)

t.describe("package scripts", function()
  t.it("version objects compare like Xmake's", function()
    local v = pkgdef.version_object("3.5.0")
    t.ok(v:ge("3.3"))
    t.not_ok(v:ge("3.6"))
    t.ok(v:lt("4.0"))
    t.eq(v:major(), 3)
    t.eq(tostring(v), "3.5.0")
    t.eq(v:sub(1, 1), "3")
  end)

  t.it("keeps every archive URL with its hash", function()
    local pkg = { version = "1.2.3", def = {
      urls = {
        "https://mirror.example/dead-$(version).tar.gz",
        "https://x.org/pkg-$(version).tar.gz",
        { url = "https://git.example/pkg.git" },
      },
      versions = { ["1.2.3"] = "abc" },
    } }
    local urls = package.archive_urls(pkg)
    t.eq(#urls, 2)
    t.eq(urls[1].url, "https://mirror.example/dead-1.2.3.tar.gz")
    t.eq(urls[1].hash, "abc")
    t.eq(urls[2].url, "https://x.org/pkg-1.2.3.tar.gz")
  end)

  t.it("strips an alias namespace from URL versions", function()
    local pkg = { version = "xorg:2023.2", def = {
      urls = { { url = "https://x/$(version).tar.gz", alias = "xorg" } },
      versions = { ["xorg:2023.2"] = "a" },
    } }
    local urls = package.archive_urls(pkg)
    t.eq(urls[1].url, "https://x/2023.2.tar.gz")
    t.eq(urls[1].hash, "a")
  end)

  t.it("os.trycp and os.tryrm ignore missing sources", function()
    local osops = require("luamake.osops")
    local dir = fixture("osops")
    util.mkdir_p(dir)
    util.write_file(dir .. "/a.txt", "x")
    t.ok(osops.trycp(dir .. "/a.txt", dir .. "/b.txt"))
    t.ok(util.exists(dir .. "/b.txt"))
    t.not_ok(osops.trycp(dir .. "/missing.txt", dir .. "/c.txt"))
    t.not_ok(util.exists(dir .. "/c.txt"))
    t.ok(osops.tryrm(dir .. "/missing-*.txt") == nil)
  end)
end)

-- Minimal ustar writer used to build malicious archives. typeflag: "0" file,
-- "1" hardlink, "2" symlink, "6" fifo. linkname only matters for links.
local function tar_header(name, size, typeflag, linkname)
  local function field(value, len)
    value = tostring(value)
    return value .. string.rep("\0", len - #value)
  end
  local header = table.concat({
    field(name, 100), field("0000644", 8), field("0000000", 8), field("0000000", 8),
    field(string.format("%011o", size), 12), field(string.format("%011o", 0), 12),
    "        ", typeflag or "0", field(linkname or "", 100), "ustar\0" .. "00",
  })
  header = header .. string.rep("\0", 512 - #header)
  local sum = 0
  for i = 1, #header do sum = sum + header:byte(i) end
  return header:sub(1, 148) .. string.format("%06o", sum) .. "\0 " .. header:sub(157)
end

local function tar_pad(content)
  content = content or ""
  local rem = #content % 512
  if rem == 0 then return content end
  return content .. string.rep("\0", 512 - rem)
end

local function make_tar(name, content)
  return tar_header(name, #content) .. tar_pad(content) .. string.rep("\0", 1024)
end

local function make_entry_tar(name, typeflag, linkname)
  return tar_header(name, 0, typeflag, linkname) .. string.rep("\0", 1024)
end

t.describe("package manager", function()
  local function make_repo(root)
    util.remove_all(root, ROOT)
    local repo = util.join(root, "project/repo")
    local function pkg(name, version, deps, includedir)
      local dir = util.join(repo, "packages", name, version)
      local manifest = "return { name = " .. string.format("%q", name)
        .. ", version = " .. string.format("%q", version)
        .. ", includedirs = { " .. string.format("%q", includedir or "src") .. " }"
        .. (deps and (", deps = { " .. string.format("%q", deps) .. " }") or "") .. " }\n"
      util.write_file(util.join(dir, "luamake.pkg"), manifest)
      util.write_file(util.join(dir, "src", name .. ".lua"), "return " .. string.format("%q", name .. version) .. "\n")
    end
    pkg("foo", "1.0.0")
    pkg("foo", "1.2.0")
    pkg("bar", "2.0.0", "foo >=1.0")
    util.write_file(util.join(root, "project/xmake.lua"), [[
add_requires("bar >=1.0")
add_repositories("repo")

target("app")
    set_kind("binary")
    add_files("main.lua")
]])
    util.write_file(util.join(root, "project/main.lua"), "print('app')\n")
    require("luamake.glob").invalidate()
  end

  t.it("resolves transitive deps and writes a lockfile", function()
    local root = fixture("resolve")
    make_repo(root)
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    local packages = package.prepare(project, {})
    t.eq(#packages, 2)
    local by_name = {}
    for _, pkg in ipairs(packages) do by_name[pkg.name] = pkg end
    t.eq(by_name.foo.version, "1.2.0")
    t.eq(by_name.bar.version, "2.0.0")
    t.ok(util.exists(util.join(root, "project/luamake.lock")), "lockfile written")
    t.ok(util.exists(util.join(root, "project/.luamake/packages/foo-1.2.0/src/foo.lua")))
    local found = false
    for _, dir in ipairs(project.includedirs) do
      if dir:find("foo%-1.2.0/src") then found = true end
    end
    t.ok(found, "package include dir added to the project")
  end)

  t.it("reconsiders a selection when a later constraint conflicts", function()
    local root = fixture("reconsider")
    util.remove_all(root, ROOT)
    util.write_file(util.join(root, "project/xmake.lua"), [[
package("alpha")
    add_urls("https://example.invalid/alpha-$(version).tar.gz")
    add_versions("3.0", "h3")
    add_versions("2.0", "h2")
    on_install(function() end)
package_end()
package("beta")
    add_urls("https://example.invalid/beta-$(version).tar.gz")
    add_versions("3.0", "b3")
    add_versions("2.0", "b2")
    add_versions("1.0", "b1")
    on_load(function(package)
        if package:version():ge("3.0") then package:add("deps", "alpha 2.0") end
    end)
    on_install(function() end)
package_end()
add_requires("alpha", "beta")
target("app")
    set_kind("phony")
]])
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    local requirements = package.collect_requirements(project)
    local resolved = package.resolve_graph(project, requirements, nil, { offline = true })
    local by_name = {}
    for _, pkg in ipairs(resolved) do by_name[pkg.name] = pkg end
    -- Without reconsideration the search settles for beta 1.0 to keep
    -- alpha 3.0; the later constraint must revise alpha instead.
    t.eq(by_name.alpha.version, "2.0")
    t.eq(by_name.beta.version, "3.0")
  end)

  t.it("keeps a valid solution when the preferred constraints cannot be met", function()
    local root = fixture("reconsider-fallback")
    util.remove_all(root, ROOT)
    util.write_file(util.join(root, "project/xmake.lua"), [[
package("alpha")
    add_urls("https://example.invalid/alpha-$(version).tar.gz")
    add_versions("3.0", "h3")
    on_install(function() end)
package_end()
package("beta")
    add_urls("https://example.invalid/beta-$(version).tar.gz")
    add_versions("2.0", "b2")
    add_versions("1.0", "b1")
    on_load(function(package)
        if package:version():ge("2.0") then package:add("deps", "alpha 9.0") end
    end)
    on_install(function() end)
package_end()
add_requires("alpha", "beta")
target("app")
    set_kind("phony")
]])
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    local requirements = package.collect_requirements(project)
    local resolved = package.resolve_graph(project, requirements, nil, { offline = true })
    local by_name = {}
    for _, pkg in ipairs(resolved) do by_name[pkg.name] = pkg end
    -- alpha 9.0 does not exist: the resolver keeps the complete solution it
    -- had instead of failing, and warns.
    t.eq(by_name.alpha.version, "3.0")
    t.eq(by_name.beta.version, "1.0")
  end)

  -- Inline package definitions resolve offline: no network, no compiler.
  -- Every successful resolution is also checked against the invariant that a
  -- returned solution satisfies each root requirement and each selected
  -- package's dependencies.
  local function resolve_inline(name, source, lock)
    local root = fixture(name)
    util.remove_all(root, ROOT)
    util.write_file(util.join(root, "project/xmake.lua"), source)
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    local requirements = package.collect_requirements(project)
    local resolved, err = package.resolve_graph(project, requirements, lock, { offline = true })
    local by_name = {}
    for _, pkg in ipairs(resolved or {}) do by_name[pkg.name] = pkg end
    if resolved then
      local valid, why = package.validate_graph(project, requirements, resolved)
      t.ok(valid, "the solution satisfies every requirement: " .. tostring(why))
    end
    return by_name, err
  end

  local function pkg_source(name, versions, extra)
    local lines = {
      'package("' .. name .. '")',
      '    add_urls("https://example.invalid/' .. name .. '-$(version).tar.gz")',
    }
    for _, version in ipairs(versions) do
      lines[#lines + 1] = '    add_versions("' .. version .. '", "' .. version .. '")'
    end
    if extra then lines[#lines + 1] = extra end
    lines[#lines + 1] = '    on_install(function() end)'
    lines[#lines + 1] = 'package_end()'
    return table.concat(lines, "\n")
  end

  local app_target = '\ntarget("app")\n    set_kind("phony")\n'

  t.it("rejects contradictory transitive constraints with a full diagnostic", function()
    local by_name, err = resolve_inline("conflict-transitive", table.concat({
      pkg_source("gamma", { "2.0", "1.0" }),
      pkg_source("beta", { "1.0" },
        '    on_load(function(package) package:add("deps", "gamma >=2.0") end)'),
      pkg_source("delta", { "1.0" },
        '    on_load(function(package) package:add("deps", "gamma <2.0") end)'),
      'add_requires("beta", "delta")',
    }, "\n") .. app_target)
    t.ok(by_name == nil or next(by_name) == nil, "no invalid solution is reported")
    t.ok(err, "the resolution fails")
    for _, expected in ipairs({ "gamma", ">=2.0", "<2.0", "beta 1.0", "delta 1.0", "available 2.0, 1.0" }) do
      t.ok(err:find(expected, 1, true), "diagnostic mentions " .. expected .. ": " .. tostring(err))
    end
  end)

  t.it("intersects the constraints of a diamond dependency", function()
    local by_name, err = resolve_inline("diamond", table.concat({
      pkg_source("gamma", { "3.0", "2.0", "1.0" }),
      pkg_source("beta", { "1.0" },
        '    on_load(function(package) package:add("deps", "gamma >=1.0") end)'),
      pkg_source("delta", { "1.0" },
        '    on_load(function(package) package:add("deps", "gamma <=2.0") end)'),
      'add_requires("beta", "delta")',
    }, "\n") .. app_target)
    t.eq(err, nil)
    -- The highest version satisfying both parents, not the highest overall.
    t.eq(by_name.gamma.version, "2.0")
  end)

  t.it("treats a partial version in a requirement as a wildcard", function()
    local by_name, err = resolve_inline("partial-version", table.concat({
      pkg_source("alpha", { "1.1.0", "1.0.5" }),
      'add_requires("alpha 1.0")',
    }, "\n") .. app_target)
    t.eq(err, nil)
    t.eq(by_name.alpha.version, "1.0.5")
  end)

  t.it("drops an optional package that cannot be resolved", function()
    local by_name, err = resolve_inline("optional-missing",
      'add_requires("ghost", {optional = true})' .. app_target)
    t.eq(err, nil)
    t.eq(by_name.ghost, nil)
  end)

  t.it("keeps a resolvable optional package", function()
    local by_name, err = resolve_inline("optional-present", table.concat({
      pkg_source("alpha", { "1.0" }),
      'add_requires("alpha", {optional = true})',
    }, "\n") .. app_target)
    t.eq(err, nil)
    t.eq(by_name.alpha.version, "1.0")
  end)

  t.it("a hard requirement is never dropped as optional", function()
    local by_name, err = resolve_inline("optional-then-required", table.concat({
      pkg_source("beta", { "1.0" },
        '    on_load(function(package) package:add("deps", "ghost") end)'),
      'add_requires("ghost", {optional = true})',
      'add_requires("beta")',
    }, "\n") .. app_target)
    t.ok(by_name == nil or next(by_name) == nil)
    t.ok(err and err:find("ghost", 1, true), "the hard requirement is reported: " .. tostring(err))
  end)

  t.it("ignores a stale lockfile entry", function()
    local by_name, err = resolve_inline("stale-lock", table.concat({
      pkg_source("alpha", { "2.0", "1.0" }),
      'add_requires("alpha >=2.0")',
    }, "\n") .. app_target, { alpha = { version = "1.0" } })
    t.eq(err, nil)
    t.eq(by_name.alpha.version, "2.0")
  end)

  t.it("prefers a lockfile version that still satisfies the constraints", function()
    local by_name, err = resolve_inline("fresh-lock", table.concat({
      pkg_source("alpha", { "2.0", "1.0" }),
      'add_requires("alpha")',
    }, "\n") .. app_target, { alpha = { version = "1.0" } })
    t.eq(err, nil)
    t.eq(by_name.alpha.version, "1.0")
  end)

  t.it("resolves a dependency cycle without looping", function()
    local by_name, err = resolve_inline("cycle", table.concat({
      pkg_source("alpha", { "1.0" },
        '    on_load(function(package) package:add("deps", "beta") end)'),
      pkg_source("beta", { "1.0" },
        '    on_load(function(package) package:add("deps", "alpha") end)'),
      'add_requires("alpha")',
    }, "\n") .. app_target)
    t.eq(err, nil)
    t.eq(by_name.alpha.version, "1.0")
    t.eq(by_name.beta.version, "1.0")
  end)

  t.it("reports an unsatisfiable cycle instead of looping", function()
    local by_name, err = resolve_inline("cycle-conflict", table.concat({
      pkg_source("alpha", { "1.0" }),
      pkg_source("beta", { "1.0" },
        '    on_load(function(package) package:add("deps", "alpha >=2.0") end)'),
      'add_requires("alpha", "beta")',
    }, "\n") .. app_target)
    t.ok(by_name == nil or next(by_name) == nil)
    t.ok(err and err:find("alpha", 1, true), "the cycle's constraint is reported: " .. tostring(err))
  end)

  t.it("is deterministic and independent of the declaration order", function()
    local definitions = table.concat({
      pkg_source("alpha", { "3.0", "2.0" }),
      pkg_source("beta", { "3.0", "2.0", "1.0" },
        '    on_load(function(package)\n'
        .. '        if package:version():ge("3.0") then package:add("deps", "alpha 2.0") end\n'
        .. '    end)'),
    }, "\n")
    local first = resolve_inline("order-a", definitions .. '\nadd_requires("alpha", "beta")\n' .. app_target)
    local second = resolve_inline("order-b", definitions .. '\nadd_requires("beta", "alpha")\n' .. app_target)
    local repeat_first = resolve_inline("order-a", definitions .. '\nadd_requires("alpha", "beta")\n' .. app_target)
    t.eq(first.alpha.version, "2.0")
    t.eq(first.beta.version, "3.0")
    -- The later constraint revises the earlier choice, and the result does
    -- not depend on the order the requirements were declared in.
    t.eq(second.alpha.version, first.alpha.version)
    t.eq(second.beta.version, first.beta.version)
    t.eq(repeat_first.alpha.version, first.alpha.version)
    t.eq(repeat_first.beta.version, first.beta.version)
  end)

  t.it("reuses the lockfile in offline mode", function()
    local root = fixture("resolve")
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    local packages = package.prepare(project, { offline = true })
    t.eq(#packages, 2)
  end)

  t.it("fails offline when nothing is cached and the repo is remote", function()
    local root = fixture("offline")
    util.remove_all(root, ROOT)
    util.write_file(util.join(root, "project/xmake.lua"), [[
add_requires("foo")
add_repositories("https://127.0.0.1:1/nonexistent")
target("app")
    set_kind("phony")
]])
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    t.error_matches(function()
      package.prepare(project, { offline = true })
    end, "cannot resolve package")
  end)

  t.it("installs archive packages and verifies their hash", function()
    local root = fixture("archive")
    util.remove_all(root, ROOT)
    local pkgdir = util.join(root, "srcpkg")
    util.write_file(util.join(pkgdir, "luamake.pkg"),
      "return { name = \"zipfoo\", version = \"3.0.0\", includedirs = { \"src\" } }\n")
    util.write_file(util.join(pkgdir, "src/zipfoo.lua"), "return 1\n")
    util.mkdir_p(util.join(root, "project/repo"))
    t.ok(util.exec("tar -czf " .. util.shell_quote(util.join(root, "project/repo/zipfoo-3.0.0.tar.gz"))
      .. " -C " .. util.shell_quote(pkgdir) .. " ."), "archive created")
    local archive = util.join(root, "project/repo/zipfoo-3.0.0.tar.gz")
    local hash = sha256.sha256_file(archive)
    util.write_file(util.join(root, "project/repo/index.lua"),
      "return { { name = \"zipfoo\", version = \"3.0.0\", url = \"zipfoo-3.0.0.tar.gz\", sha256 = \""
      .. hash .. "\" } }\n")
    util.write_file(util.join(root, "project/xmake.lua"), [[
add_requires("zipfoo")
add_repositories("repo")
target("app")
    set_kind("phony")
]])
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    local packages = package.prepare(project, {})
    t.eq(#packages, 1)
    t.eq(packages[1].version, "3.0.0")
    t.ok(util.exists(util.join(root, "project/.luamake/packages/zipfoo-3.0.0/src/zipfoo.lua")))

    -- tampered hash must fail
    util.remove_all(util.join(root, "project/.luamake"), ROOT)
    util.write_file(util.join(root, "project/repo/index.lua"),
      "return { { name = \"zipfoo\", version = \"3.0.0\", url = \"zipfoo-3.0.0.tar.gz\", sha256 = \"deadbeef\" } }\n")
    local project2 = Project.new(util.join(root, "project"), "xmake.lua"):load()
    t.error_matches(function() package.prepare(project2, {}) end, "integrity check failed")
  end)

  t.it("rejects archive entries escaping the destination", function()
    local root = fixture("unsafe")
    util.remove_all(root, ROOT)
    util.mkdir_p(root)
    local archive = util.join(root, "evil.tar")
    util.write_file(archive, make_tar("../evil.lua", "os.exit(1)\n"))
    t.error_matches(function()
      package.extract(archive, util.join(root, "out"))
    end, "unsafe archive entry")
    t.not_ok(util.exists(util.join(root, "evil.lua")))
  end)

  t.it("rejects hardlinks and special files", function()
    local root = fixture("unsafe-types")
    util.remove_all(root, ROOT)
    util.mkdir_p(root)
    -- The archive is built byte by byte: Android denies creating real
    -- hardlinks (and may deny FIFOs) in app data, but the extractor must
    -- reject the TAR entry types regardless of the host filesystem.
    local hardlink = util.join(root, "hardlink.tar")
    util.write_file(hardlink, make_entry_tar("hard.txt", "1", "a.txt"))
    t.error_matches(function()
      package.extract(hardlink, util.join(root, "out-hardlink"))
    end, "unsafe archive entry type")
    local fifo = util.join(root, "fifo.tar")
    util.write_file(fifo, make_entry_tar("pipe", "6"))
    t.error_matches(function()
      package.extract(fifo, util.join(root, "out-fifo"))
    end, "unsafe archive entry type")
  end)

  t.it("enforces the extraction size limit", function()
    local root = fixture("bomb")
    util.remove_all(root, ROOT)
    util.mkdir_p(root)
    local archive = util.join(root, "big.tar")
    util.write_file(archive, make_tar("big.bin", string.rep("x", 2048)))
    t.error_matches(function()
      package.extract(archive, util.join(root, "out"), { max_bytes = 512 })
    end, "byte limit")
  end)

  t.it("leaves no partial download behind", function()
    local root = fixture("download")
    util.remove_all(root, ROOT)
    util.write_file(util.join(root, "project/xmake.lua"),
      "set_project('download')\ntarget('app')\n    set_kind('phony')\n")
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    t.error_matches(function()
      package.download(project, "http://127.0.0.1:1/nope.tar.gz", {})
    end, "download failed")
    local downloads = package.cache_root(project) .. "/downloads"
    local listing = util.exec_capture("ls -A " .. util.shell_quote(downloads) .. " 2>/dev/null") or ""
    t.eq(listing, "")
  end)

  t.it("removes installed packages", function()
    local root = fixture("resolve")
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    local removed = package.remove(project, "foo")
    t.eq(removed, 1)
    t.not_ok(util.exists(util.join(root, "project/.luamake/packages/foo-1.2.0")))
  end)

  t.it("applies add_packages settings to the target", function()
    local root = fixture("target-packages")
    util.remove_all(root, ROOT)
    local repo = util.join(root, "project/repo")
    local dir = util.join(repo, "packages/foo/1.0.0")
    util.write_file(util.join(dir, "luamake.pkg"),
      "return { name = \"foo\", version = \"1.0.0\", includedirs = { \"inc\" }, defines = { \"FOO=1\" }, links = { \"foo\" } }\n")
    util.write_file(util.join(dir, "inc/foo.h"), "")
    util.write_file(util.join(root, "project/xmake.lua"), [[
add_requires("foo")
add_repositories("repo")
target("app")
    set_kind("binary")
    add_files("main.lua")
    add_packages("foo")
]])
    util.write_file(util.join(root, "project/main.lua"), "print('app')\n")
    require("luamake.glob").invalidate()
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    package.prepare(project, {})
    local target = project:get("app")
    local inc, def, link = false, false, false
    for _, value in ipairs(target.includedirs) do
      if value:find("foo%-1%.0%.0/inc") then inc = true end
    end
    for _, value in ipairs(target.defines) do if value == "FOO=1" then def = true end end
    for _, value in ipairs(target.links) do if value == "foo" then link = true end end
    t.ok(inc, "include dir applied")
    t.ok(def, "define applied")
    t.ok(link, "link applied")
  end)

  t.it("backtracks when a dependency constrains a package", function()
    local root = fixture("backtrack")
    util.remove_all(root, ROOT)
    local repo = util.join(root, "project/repo")
    local function pkg(name, version, deps)
      local dir = util.join(repo, "packages", name, version)
      util.write_file(util.join(dir, "luamake.pkg"),
        "return { name = " .. string.format("%q", name) .. ", version = "
        .. string.format("%q", version) .. ", deps = { "
        .. (deps and string.format("%q", deps) or "") .. " } }\n")
    end
    pkg("foo", "1.0.0")
    pkg("foo", "2.0.0")
    pkg("bar", "1.0.0", "foo <2.0")
    pkg("baz", "1.0.0", "foo >=1.0")
    util.write_file(util.join(root, "project/xmake.lua"), [[
add_requires("bar", "baz")
add_repositories("repo")
target("app")
    set_kind("phony")
]])
    require("luamake.glob").invalidate()
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    local packages = package.prepare(project, {})
    local by_name = {}
    for _, p in ipairs(packages) do by_name[p.name] = p end
    t.eq(by_name.foo.version, "1.0.0", "backtracked to the version both constraints accept")
    t.eq(#packages, 3)
  end)

  t.it("reports an unresolvable version conflict", function()
    local root = fixture("conflict")
    util.remove_all(root, ROOT)
    local repo = util.join(root, "project/repo")
    local function pkg(name, version, deps)
      local dir = util.join(repo, "packages", name, version)
      util.write_file(util.join(dir, "luamake.pkg"),
        "return { name = " .. string.format("%q", name) .. ", version = "
        .. string.format("%q", version) .. ", deps = { "
        .. (deps and string.format("%q", deps) or "") .. " } }\n")
    end
    pkg("foo", "1.0.0")
    pkg("foo", "2.0.0")
    pkg("bar", "1.0.0", "foo <2.0")
    pkg("baz", "1.0.0", "foo >=2.0")
    util.write_file(util.join(root, "project/xmake.lua"), [[
add_requires("bar", "baz")
add_repositories("repo")
target("app")
    set_kind("phony")
]])
    require("luamake.glob").invalidate()
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    t.error_matches(function() package.prepare(project, {}) end, "cannot resolve package")
  end)

  t.it("drops an optional dependency that cannot be resolved", function()
    local root = fixture("optional")
    util.remove_all(root, ROOT)
    util.write_file(util.join(root, "project/xmake.lua"), [[
add_requires("does-not-exist", {optional = true})
target("app")
    set_kind("phony")
]])
    require("luamake.glob").invalidate()
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    local packages = package.prepare(project, {})
    t.eq(#packages, 0)
  end)

  t.it("does not drop a hard dependency because of an earlier optional one", function()
    local root = fixture("optional-hard")
    util.remove_all(root, ROOT)
    local repo = util.join(root, "project/repo")
    local dir = util.join(repo, "packages/host/1.0.0")
    util.write_file(util.join(dir, "luamake.pkg"),
      "return { name = \"host\", version = \"1.0.0\", deps = { \"ghost\" } }\n")
    util.write_file(util.join(root, "project/xmake.lua"), [[
add_requires("ghost", {optional = true})
add_requires("host")
add_repositories("repo")
target("app")
    set_kind("phony")
]])
    require("luamake.glob").invalidate()
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    -- ghost is optional for the project but required by host: it must not be
    -- dropped silently.
    t.error_matches(function() package.prepare(project, {}) end, "cannot resolve package")
  end)

  t.it("pkg update ignores the lock without losing it", function()
    local root = fixture("update-lock")
    util.remove_all(root, ROOT)
    local repo = util.join(root, "project/repo")
    local function pkg(name, version)
      local dir = util.join(repo, "packages", name, version)
      util.write_file(util.join(dir, "luamake.pkg"),
        "return { name = " .. string.format("%q", name) .. ", version = "
        .. string.format("%q", version) .. " }\n")
    end
    pkg("foo", "1.0.0")
    pkg("foo", "2.0.0")
    local script = util.join(root, "project/xmake.lua")
    util.write_file(script, [[
add_requires("foo")
add_repositories("repo")
target("app")
    set_kind("phony")
]])
    require("luamake.glob").invalidate()
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    t.eq(package.prepare(project)[1].version, "2.0.0")
    package.write_lock(project, { { name = "foo", version = "1.0.0", source = "repo",
      sha256 = "", git_commit = "", kind = "dir", configs = {} } })
    t.eq(package.prepare(project)[1].version, "1.0.0", "the lock was not preferred")
    t.eq(package.prepare(project, { ignore_lock = true })[1].version, "2.0.0",
      "update did not ignore the lock")
    -- a failed resolution never deletes or rewrites the lockfile
    local before = util.read_file(package.lock_path(project))
    util.write_file(script, 'add_requires("missing")\nadd_repositories("repo")\ntarget("app")\n    set_kind("phony")\n')
    require("luamake.glob").invalidate()
    local broken = Project.new(util.join(root, "project"), "xmake.lua"):load()
    t.error_matches(function() package.prepare(broken, { ignore_lock = true }) end, "cannot resolve")
    t.eq(util.read_file(package.lock_path(project)), before)
  end)

  t.it("rejects a symlink that escapes by a shared path prefix", function()
    local root = fixture("extract-prefix")
    util.remove_all(root, ROOT)
    util.mkdir_p(root .. "/archive/src")
    util.exec("ln -s ../../pkg-evil " .. util.shell_quote(root .. "/archive/src/esc"))
    util.exec("tar -czf " .. util.shell_quote(root .. "/evil.tar.gz")
      .. " -C " .. util.shell_quote(root .. "/archive") .. " .")
    -- ../pkg-evil from run/pkg/src resolves to run/pkg-evil, a sibling that
    -- shares the "run/pkg" string prefix: it must still be rejected.
    t.error_matches(function()
      package.extract(root .. "/evil.tar.gz", root .. "/run/pkg")
    end, "unsafe symlink")
  end)

  t.it("keys installs by package configuration", function()
    local root = fixture("configs")
    util.remove_all(root, ROOT)
    local repo = util.join(root, "project/repo")
    local dir = util.join(repo, "packages/foo/1.0.0")
    util.write_file(util.join(dir, "luamake.pkg"),
      "return { name = \"foo\", version = \"1.0.0\", includedirs = { \"src\" } }\n")
    util.write_file(util.join(dir, "src/foo.lua"), "return 1\n")
    util.write_file(util.join(root, "project/xmake.lua"), [[
add_requires("foo", {configs = {fast = true}})
add_repositories("repo")
target("app")
    set_kind("phony")
]])
    require("luamake.glob").invalidate()
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    local packages = package.prepare(project, {})
    t.eq(packages[1].configs.fast, true)
    t.ok(packages[1].dir:match("foo%-1%.0%.0%-%x%x%x%x%x%x%x%x") ~= nil, "config suffix in install dir")
  end)

  t.it("builds and consumes an inline package definition", function()
    local root = fixture("inline-package")
    util.remove_all(root, ROOT)
    local project_dir = util.join(root, "project")
    local src = util.join(root, "hello-src")
    util.write_file(util.join(src, "hello.h"), "#define HELLO 1\n")
    local archive = util.join(root, "hello-1.0.0.tar.gz")
    t.ok(util.exec("tar -czf " .. util.shell_quote(archive) .. " -C "
      .. util.shell_quote(src) .. " ."), "archive created")
    local hash = sha256.sha256_file(archive)
    util.write_file(util.join(project_dir, "xmake.lua"), string.format([[
package("hello")
    set_urls("file://%s")
    add_versions("1.0.0", "%s")
    on_install(function (package)
        os.cp("hello.h", package:installdir("include"))
    end)
package_end()

add_requires("hello 1.0.0")
target("app")
    set_kind("binary")
    add_files("main.lua")
    add_packages("hello")
]], archive, hash))
    util.write_file(util.join(project_dir, "main.lua"), "print('app')\n")
    require("luamake.glob").invalidate()
    local project = Project.new(project_dir, "xmake.lua"):load()
    local packages = package.prepare(project, {})
    t.eq(#packages, 1)
    local installed = util.join(project_dir, ".luamake/packages/hello-1.0.0/include/hello.h")
    t.ok(util.exists(installed), "on_install copied the header")
    local target = project:get("app")
    local found = false
    for _, value in ipairs(target.includedirs) do
      if value:find("hello%-1%.0%.0/include") then found = true end
    end
    t.ok(found, "package include dir applied")

    -- Offline reuse: the download cache and install dir are enough.
    util.remove_all(util.join(project_dir, "luamake.lock"), ROOT)
    local offline_project = Project.new(project_dir, "xmake.lua"):load()
    local offline_packages = package.prepare(offline_project, { offline = true })
    t.eq(#offline_packages, 1)
    t.eq(offline_packages[1].version, "1.0.0")
  end)

  t.it("reinstalls the same locked package offline", function()
    local root = fixture("reproducible")
    util.remove_all(root, ROOT)
    local repo = util.join(root, "project/repo")
    local dir = util.join(repo, "packages/foo/1.0.0")
    util.write_file(util.join(dir, "luamake.pkg"),
      "return { name = \"foo\", version = \"1.0.0\", includedirs = { \"src\" } }\n")
    util.write_file(util.join(dir, "src/foo.lua"), "return 1\n")
    util.write_file(util.join(root, "project/xmake.lua"), [[
add_requires("foo >= 1.0")
add_repositories("repo")
target("app")
    set_kind("phony")
]])
    require("luamake.glob").invalidate()
    local first = package.prepare(Project.new(util.join(root, "project"), "xmake.lua"):load(), {})
    t.eq(#first, 1)
    local installed = util.join(root, "project/.luamake/packages/foo-1.0.0/src/foo.lua")
    local before = sha256.sha256_file(installed)
    util.remove_all(util.join(root, "project/.luamake/packages"), ROOT)
    local second = package.prepare(Project.new(util.join(root, "project"), "xmake.lua"):load(),
      { offline = true })
    t.eq(#second, 1)
    t.eq(second[1].version, "1.0.0")
    t.eq(sha256.sha256_file(installed), before, "same installed content")
    t.ok(util.exists(util.join(root, "project/luamake.lock")), "lockfile kept")
  end)

  t.it("rejects a zip archive escaping the destination", function()
    if not util.exec("command -v python3 >/dev/null 2>&1") then return end
    local root = fixture("unsafe-zip")
    util.remove_all(root, ROOT)
    util.mkdir_p(root)
    local archive = util.join(root, "evil.zip")
    t.ok(util.exec("python3 -c "
      .. util.shell_quote("import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w'); z.writestr('../evil.lua','os.exit(1)'); z.close()")
      .. " " .. util.shell_quote(archive)), "zip created")
    t.error_matches(function()
      package.extract(archive, util.join(root, "out"))
    end, "unsafe archive entry")
    t.not_ok(util.exists(util.join(root, "evil.lua")))
  end)

  t.it("uses the shared package cache when configured", function()
    local root = fixture("shared-cache")
    util.remove_all(root, ROOT)
    local repo = util.join(root, "project/repo")
    local dir = util.join(repo, "packages/foo/1.0.0")
    util.write_file(util.join(dir, "luamake.pkg"),
      "return { name = \"foo\", version = \"1.0.0\", includedirs = { \"src\" } }\n")
    util.write_file(util.join(dir, "src/foo.lua"), "return 1\n")
    util.write_file(util.join(root, "project/xmake.lua"), [[
add_requires("foo")
add_repositories("repo")
target("app")
    set_kind("phony")
]])
    require("luamake.glob").invalidate()
    local cache = util.join(root, "shared")
    local project = Project.new(util.join(root, "project"), "xmake.lua"):load()
    project.package_cache = cache
    package.prepare(project, {})
    t.ok(util.exists(util.join(cache, "packages/foo-1.0.0/src/foo.lua")),
      "package installed in the shared cache")
  end)

  local function run_app(dir, rel)
    return util.trim(util.exec_capture(
      "cd " .. util.shell_quote(dir) .. " && ./" .. rel .. " 2>&1") or "")
  end

  -- The running interpreter may be called lua5.4 (Termux) or be a wrapper:
  -- resolve it to an executable path before embedding it in a package recipe.
  local function resolve_interpreter()
    local current = util.interpreter()
    local found = util.trim(util.exec_capture("command -v " .. util.shell_quote(current)) or "")
    if found ~= "" then return found end
    for _, name in ipairs({ "lua5.4", "lua5.5", "lua5.3", "lua5.2", "lua5.1", "lua", "luajit" }) do
      found = util.trim(util.exec_capture("command -v " .. name) or "")
      if found ~= "" then return found end
    end
    return current
  end

  t.it("end-to-end: a Lua package is pinned, installed, consumed, rerun offline and removed", function()
    local root = fixture("flow-lua")
    util.remove_all(root, ROOT)
    local src = util.join(root, "luaq-src")
    util.write_file(util.join(src, "luaq.lua"),
      "local M = {}\nfunction M.greet(name) return 'hello ' .. name end\nreturn M\n")
    local archive = util.join(root, "luaq-1.0.0.tar.gz")
    t.ok(util.exec("tar -czf " .. util.shell_quote(archive) .. " -C "
      .. util.shell_quote(src) .. " ."), "archive created")
    local hash = sha256.sha256_file(archive)
    local project_dir = util.join(root, "project")
    util.write_file(util.join(project_dir, "xmake.lua"), string.format([[
package("luaq")
    set_urls("file://%s")
    add_versions("1.0.0", "%s")
    add_includedirs(".")
    on_install(function (package)
        os.cp("luaq.lua", package:installdir())
    end)
package_end()

add_requires("luaq 1.0.0")
target("app")
    set_kind("binary")
    add_files("main.lua")
    add_packages("luaq")
]], archive, hash))
    util.write_file(util.join(project_dir, "main.lua"),
      "local q = require('luaq')\nprint(q.greet('termux'))\n")
    require("luamake.glob").invalidate()

    local project = Project.new(project_dir, "xmake.lua"):load()
    local packages = package.prepare(project, {})
    t.eq(#packages, 1)
    local installed = util.join(project_dir, ".luamake/packages/luaq-1.0.0/luaq.lua")
    t.ok(util.exists(installed), "package installed")
    t.ok(util.exists(util.join(project_dir, "luamake.lock")), "lockfile written")
    local first_hash = sha256.sha256_file(installed)

    build.build(project, { project:get("app") }, { jobs = 2 })
    t.eq(run_app(project_dir, "build/bin/app"), "hello termux", "consumer runs the package")

    -- Two clean installs from the same lockfile are identical in content.
    util.remove_all(util.join(project_dir, ".luamake/packages"), ROOT)
    local offline_project = Project.new(project_dir, "xmake.lua"):load()
    local offline = package.prepare(offline_project, { offline = true })
    t.eq(#offline, 1)
    t.eq(sha256.sha256_file(installed), first_hash, "second install is identical")
    build.build(offline_project, { offline_project:get("app") }, { jobs = 2 })
    t.eq(run_app(project_dir, "build/bin/app"), "hello termux", "offline reinstall still runs")

    t.eq(package.remove(Project.new(project_dir, "xmake.lua"):load(), "luaq"), 1)
    t.not_ok(util.exists(util.join(project_dir, ".luamake/packages/luaq-1.0.0")),
      "package removed")
  end)

  t.it("end-to-end: a native package built by luamake is consumed and linked", function()
    local root = fixture("flow-native")
    util.remove_all(root, ROOT)
    local src = util.join(root, "mathx-src")
    util.write_file(util.join(src, "src/mathx.h"), "int mathx_add(int a, int b);\n")
    util.write_file(util.join(src, "src/mathx.c"),
      "int mathx_add(int a, int b) { return a + b; }\n")
    util.write_file(util.join(src, "xmake.lua"), [[
target("mathx")
    set_kind("static")
    add_files("src/mathx.c")
    set_outputdir("build/lib")
]])
    local archive = util.join(root, "mathx-1.0.0.tar.gz")
    t.ok(util.exec("tar -czf " .. util.shell_quote(archive) .. " -C "
      .. util.shell_quote(src) .. " ."), "archive created")
    local hash = sha256.sha256_file(archive)
    local project_dir = util.join(root, "project")
    util.write_file(util.join(project_dir, "xmake.lua"), string.format([[
package("mathx")
    set_urls("file://%s")
    add_versions("1.0.0", "%s")
    add_includedirs("include")
    add_linkdirs("lib")
    add_links("mathx")
    on_install(function (package)
        os.execv(%q, { %q, "-P", ".", "build", "-j", "2" })
        os.cp("src/mathx.h", package:installdir("include"))
        os.cp("build/lib/libmathx.a", package:installdir("lib"))
    end)
package_end()

add_requires("mathx 1.0.0")
target("app")
    set_kind("binary")
    add_files("main.c")
    add_packages("mathx")
]], archive, hash, resolve_interpreter(), util.absolute(util.join(ROOT, "bin/luamake"))))
    util.write_file(util.join(project_dir, "main.c"), [[
#include <stdio.h>
#include "mathx.h"
int main(void) { printf("%d\n", mathx_add(20, 22)); return 0; }
]])
    require("luamake.glob").invalidate()

    local project = Project.new(project_dir, "xmake.lua"):load()
    local packages = package.prepare(project, {})
    t.eq(#packages, 1)
    local installed_lib = util.join(project_dir, ".luamake/packages/mathx-1.0.0/lib/libmathx.a")
    t.ok(util.exists(installed_lib), "native library built and installed by luamake")
    t.ok(util.exists(util.join(project_dir, ".luamake/packages/mathx-1.0.0/include/mathx.h")),
      "header installed")
    local first_hash = sha256.sha256_file(installed_lib)

    build.build(project, { project:get("app") }, { jobs = 2 })
    t.eq(run_app(project_dir, "build/bin/app"), "42", "consumer links and runs")

    util.remove_all(util.join(project_dir, ".luamake/packages"), ROOT)
    local offline_project = Project.new(project_dir, "xmake.lua"):load()
    local offline = package.prepare(offline_project, { offline = true })
    t.eq(#offline, 1)
    t.eq(sha256.sha256_file(installed_lib), first_hash, "second native install is identical")
    build.build(offline_project, { offline_project:get("app") }, { jobs = 2 })
    t.eq(run_app(project_dir, "build/bin/app"), "42", "offline native reinstall runs")

    t.eq(package.remove(Project.new(project_dir, "xmake.lua"):load(), "mathx"), 1)
    t.not_ok(util.exists(util.join(project_dir, ".luamake/packages/mathx-1.0.0")))
  end)

  util.remove_all(fixture(""), ROOT)
end)
