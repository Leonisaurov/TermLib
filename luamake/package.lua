-- luamake: package manager (pure Lua).
--
-- Repositories:
--   * local directory: packages/<name>/<version>/... (directory packages)
--     plus an optional index.lua with archive entries
--   * Xmake-style repository: packages/<letter>/<name>/xmake.lua package
--     definitions (see luamake/pkgdef.lua)
--   * file://URL: same as a local directory
--   * http(s)://URL: index.lua + archives fetched with curl (documented
--     external tool; offline mode uses only the cache)
--
-- Package manifest (luamake.pkg at the package root) is a Lua file returning:
--   { name, version, description, deps = { "bar >=1.0" },
--     includedirs = { "src" }, linkdirs = {}, links = {}, defines = {} }
--
-- Lockfile: luamake.lock in the project root records the resolved graph.
-- Integrity: SHA-256 of archives / directory trees (pure Lua implementation).

local util = require("luamake.util")
local log = require("luamake.log")
local semver = require("luamake.semver")
local sha256 = require("luamake.sha256")

local M = {}

-- Directory of this module: the install driver ships next to it. It is
-- resolved through package.path first because a native runtime has no debug
-- library (LuaNC does not provide one); debug is only a fallback.
local function module_dir()
  local rel = "luamake/package.lua"
  for template in (package.path or ""):gmatch("[^;]+") do
    local candidate = template:gsub("%?", rel)
    local f = io.open(candidate, "rb")
    if f then
      f:close()
      return candidate:match("^(.*)[/\\][^/\\]*$") or "."
    end
  end
  if debug and debug.getinfo then
    local source = (debug.getinfo(1, "S").source or ""):gsub("^@", "")
    return source:match("^(.*)[/\\][^/\\]*$") or "."
  end
  return "."
end
local MODULE_DIR = module_dir()
local INSTALL_DRIVER = util.join(MODULE_DIR, "pkg_install_driver.lua")

-- ---------------------------------------------------------------------------
-- helpers
-- ---------------------------------------------------------------------------

local function quote(s) return util.shell_quote(s) end

local function repo_kind(url)
  local path = tostring(url):match("^file://(.*)$")
  if path then return "local", path end
  if tostring(url):match("^%a[%w+.-]*://") then return "remote", url end
  return "local", tostring(url)
end

--- Filesystem path of a local repository (relative paths resolve against the
-- project root), or the URL for remote repositories.
local function repo_base(project, repo)
  if repo.kind ~= "local" then return repo.url end
  if util.is_absolute(repo.path) then return repo.path end
  return project:path(repo.path)
end

local function list_subdirs(path)
  local out = util.exec_capture(
    "find " .. quote(path) .. " -mindepth 1 -maxdepth 1 -type d -printf '%f\\n' 2>/dev/null | sort")
  local dirs = {}
  for line in (out or ""):gmatch("[^\n]+") do dirs[#dirs + 1] = line end
  return dirs
end

local function load_lua_file(path, env)
  -- A package source file is a user script: executable by design, sandboxed.
  local chunk, err = require("luamake.evaluator").load_script(path, env or {})
  if not chunk then error(err, 0) end
  local ok, result = pcall(chunk)
  if not ok then error("error loading " .. path .. ": " .. tostring(result), 0) end
  return result
end

--- Hash a directory tree (sorted relative paths + file contents).
function M.hash_dir(path)
  local parts = {}
  for _, file in ipairs(util.list_files(path)) do
    local rel = util.relative(path, file)
    parts[#parts + 1] = rel .. ":" .. sha256.sha256_file(file)
  end
  return sha256.sha256(table.concat(parts, "\n"))
end

--- Canonical string for a package configuration table.
local function config_key(configs)
  local keys = {}
  for key in pairs(configs or {}) do keys[#keys + 1] = key end
  table.sort(keys)
  local parts = {}
  for _, key in ipairs(keys) do
    parts[#parts + 1] = key .. "=" .. tostring(configs[key])
  end
  return table.concat(parts, ",")
end
M.config_key = config_key

--- Root of the package cache. A shared cache can be selected with
-- LUAMAKE_PACKAGE_CACHE (used by the external corpus runner so 14 projects
-- do not rebuild the same packages); the default is the project itself.
function M.cache_root(project)
  if project.package_cache and project.package_cache ~= "" then return project.package_cache end
  local env = os.getenv("LUAMAKE_PACKAGE_CACHE")
  if env and env ~= "" then return env end
  return project:path(".luamake")
end

-- ---------------------------------------------------------------------------
-- repositories / index
-- ---------------------------------------------------------------------------

local function repo_cache_path(project, repo)
  local key = sha256.sha256(repo.url):sub(1, 12)
  return project:path(".luamake/repos/" .. key .. ".lua")
end

local function read_index(project, repo, opts)
  local cached = repo_cache_path(project, repo)
  local base = repo_base(project, repo)
  local data
  if repo.kind == "local" then
    data = util.read_file(util.join(base, "index.lua"))
  else
    if not opts.offline then
      util.mkdir_p(util.dirname(cached))
      local url = base:gsub("/$", "") .. "/index.lua"
      local ok = util.exec("curl -fsSL -o " .. quote(cached) .. " " .. quote(url))
      if not ok then
        log.warn("cannot fetch " .. url .. " (using cache if present)")
      end
    end
    data = util.read_file(cached)
  end
  if not data then return {} end
  -- The repository index is serialized data, never a script.
  local result = require("luamake.evaluator").load_data(data, "@" .. tostring(cached))
  if not result then return {} end
  return result
end

local function repo_url_for(project, repo, entry_url)
  if entry_url:match("^%a[%w+.-]*://") or entry_url:sub(1, 1) == "/" then
    return entry_url
  end
  local base = repo_base(project, repo)
  if repo.kind == "local" then
    return util.join(base, entry_url)
  end
  return base:gsub("/$", "") .. "/" .. entry_url
end

-- Xmake-style package definitions: packages/<letter>/<name>/xmake.lua
local function xmake_definition_path(project, repo, name)
  if repo.kind ~= "local" then return nil end
  local base = repo_base(project, repo)
  local candidates = {
    util.join(base, "packages", name:sub(1, 1), name, "xmake.lua"),
    util.join(base, "packages", name:sub(1, 1):lower(), name, "xmake.lua"),
  }
  for _, path in ipairs(candidates) do
    if util.exists(path) then return path end
  end
  return nil
end

local definition_cache = {}
local function load_definition(path)
  if not definition_cache[path] then
    definition_cache[path] = require("luamake.pkgdef").load(path)
  end
  return definition_cache[path]
end

--- The package definition of `name` in any repository of the project (or an
-- inline one), without building a candidate list.
local function definition_for(project, name)
  for _, repo in ipairs(project.repositories or {}) do
    local path = xmake_definition_path(project, repo, name)
    if path then return load_definition(path) end
  end
  return (project.package_defs or {})[name]
end

local function repo_candidates(project, repo, name, opts)
  local candidates = {}
  if repo.kind == "local" then
    local pkgdir = util.join(repo_base(project, repo), "packages", name)
    for _, version in ipairs(list_subdirs(pkgdir)) do
      if semver.valid(version) then
        candidates[#candidates + 1] = {
          name = name,
          version = version,
          kind = "dir",
          path = util.join(pkgdir, version),
          source = repo.url,
        }
      end
    end
    local def_path = xmake_definition_path(project, repo, name)
    if def_path then
      local def = load_definition(def_path)
      local versioned = 0
      for version, hash in pairs(def.versions or {}) do
        versioned = versioned + 1
        candidates[#candidates + 1] = {
          name = name,
          version = version,
          kind = "source",
          def = def,
          def_path = def_path,
          sha256 = hash,
          source = repo.url,
          deps = def.deps,
        }
      end
      if versioned == 0 then
        -- Xmake accepts a package defined only by its URLs. Without any
        -- add_versions() entry a git source resolves to its default branch;
        -- the install checks out whatever HEAD the clone has.
        local git_url
        for _, raw in ipairs(def.urls or {}) do
          local url = type(raw) == "table" and (raw.url or raw[1]) or raw
          if type(url) == "string" and url:match("%.git$") then git_url = url; break end
        end
        if git_url then
          candidates[#candidates + 1] = {
            name = name,
            version = "latest",
            kind = "source",
            def = def,
            def_path = def_path,
            source = repo.url,
            deps = def.deps,
            git_default_branch = true,
          }
        end
      end
    end
  end
  for _, entry in ipairs(read_index(project, repo, opts)) do
    if entry.name == name and entry.version and semver.valid(entry.version) then
      candidates[#candidates + 1] = {
        name = name,
        version = entry.version,
        kind = "archive",
        url = repo_url_for(project, repo, entry.url or (name .. "-" .. entry.version .. ".tar.gz")),
        sha256 = entry.sha256,
        deps = entry.deps,
        source = repo.url,
      }
    end
  end
  return candidates
end

-- ---------------------------------------------------------------------------
-- system packages (interoperability with pkg-config)
-- ---------------------------------------------------------------------------

local function parse_flags(text)
  local result = { includedirs = {}, linkdirs = {}, links = {}, defines = {}, cflags = {} }
  for word in (text or ""):gmatch("%S+") do
    local inc = word:match("^%-I(.+)$")
    local lib = word:match("^%-L(.+)$")
    local link = word:match("^%-l(.+)$")
    local define = word:match("^%-D(.+)$")
    if inc then result.includedirs[#result.includedirs + 1] = inc
    elseif lib then result.linkdirs[#result.linkdirs + 1] = lib
    elseif link then result.links[#result.links + 1] = link
    elseif define then result.defines[#result.defines + 1] = define
    else result.cflags[#result.cflags + 1] = word end
  end
  return result
end

local function system_candidate(name)
  if name == "python" then
    local includes = util.exec_capture("python3-config --includes 2>/dev/null")
    if includes and includes ~= "" then
      local parsed = parse_flags(includes .. " " .. (util.exec_capture("python3-config --ldflags 2>/dev/null") or ""))
      parsed.name = "python"
      local version = util.trim(util.exec_capture("python3 --version 2>/dev/null") or "")
      parsed.version = version:gsub("^Python%s+", "") ~= "" and version:gsub("^Python%s+", "") or "system"
      return {
        name = name,
        version = parsed.version,
        kind = "system",
        manifest = parsed,
        source = "system:python3-config",
      }
    end
  end
  if not util.exec("command -v pkg-config >/dev/null 2>&1") then return nil end
  if not util.exec("pkg-config --exists " .. quote(name) .. " 2>/dev/null") then return nil end
  local cflags = util.exec_capture("pkg-config --cflags " .. quote(name) .. " 2>/dev/null") or ""
  local libs = util.exec_capture("pkg-config --libs " .. quote(name) .. " 2>/dev/null") or ""
  local version = util.trim(util.exec_capture("pkg-config --modversion " .. quote(name) .. " 2>/dev/null") or "")
  local parsed = parse_flags(cflags .. " " .. libs)
  parsed.name = name
  parsed.version = version ~= "" and version or "system"
  parsed.description = "system package detected through pkg-config"
  return {
    name = name,
    version = parsed.version,
    kind = "system",
    manifest = parsed,
    source = "system:pkg-config",
  }
end

-- ---------------------------------------------------------------------------
-- lockfile
-- ---------------------------------------------------------------------------

function M.lock_path(project)
  return project:path("luamake.lock")
end

function M.read_lock(project)
  local path = M.lock_path(project)
  local data = util.read_file(path)
  if not data then return nil end
  -- The lockfile is serialized data, never a script.
  local result = require("luamake.evaluator").load_data(data, "@luamake.lock")
  if not result then return nil end
  local map = {}
  for _, pkg in ipairs(result.packages or {}) do map[pkg.name] = pkg end
  return map
end

function M.write_lock(project, packages)
  local lines = { "return {", "  packages = {" }
  for _, pkg in ipairs(packages) do
    local configs = {}
    local keys = {}
    for key in pairs(pkg.configs or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
      configs[#configs + 1] = string.format("%s = %q", key, tostring(pkg.configs[key]))
    end
    lines[#lines + 1] = string.format(
      "    { name = %q, version = %q, source = %q, sha256 = %q, git_commit = %q, kind = %q, configs = { %s } },",
      pkg.name, pkg.version, pkg.source or "", pkg.sha256 or "", pkg.git_commit or "",
      pkg.kind or "", table.concat(configs, ", "))
  end
  lines[#lines + 1] = "  },"
  lines[#lines + 1] = "}"
  util.write_file_atomic(M.lock_path(project), table.concat(lines, "\n") .. "\n")
end

-- ---------------------------------------------------------------------------
-- install
-- ---------------------------------------------------------------------------

function M.package_dir(project, pkg)
  local suffix = ""
  local key = config_key(pkg.configs)
  if key ~= "" then suffix = "-" .. sha256.sha256(key):sub(1, 8) end
  return M.cache_root(project) .. "/packages/" .. pkg.name .. "-" .. pkg.version .. suffix
end

local function meta_path(dir)
  return util.join(dir, ".luamake-meta")
end

local function read_meta(dir)
  local data = util.read_file(meta_path(dir))
  if not data then return nil end
  local meta = {}
  for k, v in data:gmatch("([%w_]+)=([^\n]*)") do meta[k] = v end
  return meta
end

local function write_meta(dir, pkg, hash)
  util.write_file(meta_path(dir), string.format(
    "name=%s\nversion=%s\nsha256=%s\ngit_commit=%s\nsource=%s\nkind=%s\nconfigs=%s\nengines=%s\n",
    pkg.name, pkg.version, hash or "", pkg.git_commit or "", pkg.source or "", pkg.kind or "",
    config_key(pkg.configs), table.concat(pkg.engines or {}, ",")))
end

-- Serialize writers of one cache entry across projects sharing a cache.
-- The lock lives outside packages/ so listings never see it.
local function cache_lock(project, key, timeout)
  local dir = M.cache_root(project) .. "/locks"
  local name = sha256.sha256(key):sub(1, 16) .. ".lock"
  return require("luamake.lock").acquire_path(dir .. "/" .. name, { timeout = timeout or 300 })
end

--- Download an archive into the package cache.
function M.download(project, url, opts)
  opts = opts or {}
  local base = util.basename(url:gsub("%?.*$", ""))
  local cache = M.cache_root(project)
  local dest = cache .. "/downloads/" .. sha256.sha256(url):sub(1, 12) .. "-" .. base
  if util.exists(dest) then return dest end
  if opts.offline or not url:match("^https?://") then
    if not util.exists(dest) then
      error("package archive not cached and offline: " .. url, 0)
    end
    return dest
  end
  local release = cache_lock(project, "download:" .. url, 120)
  local ok, err = pcall(function()
    if util.exists(dest) then return end -- a peer downloaded it while we waited
    util.mkdir_p(util.dirname(dest))
    log.step("downloading " .. url)
    -- Download to a temporary name and rename: an interrupted transfer never
    -- leaves a truncated archive that a later run would trust.
    local tmp = dest .. ".part"
    os.remove(tmp)
    local downloaded = util.exec("curl -fsSL -o " .. quote(tmp) .. " " .. quote(url))
    if downloaded then downloaded = os.rename(tmp, dest) end
    if not downloaded then
      os.remove(tmp)
      os.remove(dest)
      error("download failed: " .. url, 0)
    end
  end)
  release()
  if not ok then error(err, 0) end
  return dest
end

--- Pre-seed the download cache with an already-present archive (for
-- reproducible offline runs). Returns the cache path.
function M.cache_archive(project, url, archive)
  local base = util.basename(url:gsub("%?.*$", ""))
  local dest = M.cache_root(project) .. "/downloads/"
    .. sha256.sha256(url):sub(1, 12) .. "-" .. base
  if not util.exists(dest) then
    util.mkdir_p(util.dirname(dest))
    if not util.exec("cp " .. quote(archive) .. " " .. quote(dest)) then
      error("cannot cache archive " .. archive, 0)
    end
  end
  return dest
end

--- Extract a tar, tar.gz or zip archive safely (rejects absolute paths,
-- "..", duplicate entries and symlinks that escape the destination).
function M.extract(archive, dest, opts)
  opts = opts or {}
  local f = io.open(archive, "rb")
  if not f then error("cannot read archive " .. archive, 0) end
  local magic = f:read(4) or ""
  f:close()
  local zipped = magic:sub(1, 2) == "PK"
  local gzipped = magic:sub(1, 2) == "\31\139"
  local tar_cmd = gzipped and "tar -tzf " or "tar -tf "
  local extract_cmd = gzipped and "tar -xzf " or "tar -xf "
  if zipped then
    tar_cmd = "unzip -Z1 "
    extract_cmd = "unzip -q "
  end
  local listing = util.exec_capture(tar_cmd .. quote(archive) .. " 2>/dev/null")
  if not listing then error("cannot list archive " .. archive, 0) end

  -- Entry types and expanded size: no hardlinks, devices or fifos, and a
  -- configurable cap against decompression bombs.
  local limit = opts.max_bytes or tonumber(os.getenv("LUAMAKE_MAX_EXTRACT") or "")
    or (4 * 1024 * 1024 * 1024)
  local total = 0
  if zipped then
    local verbose = util.exec_capture("unzip -l " .. quote(archive) .. " 2>/dev/null") or ""
    for line in verbose:gmatch("[^\n]+") do
      local size = line:match("^%s*(%d+)%s+%S+%s+%S+%s+%S+")
      if size then
        total = total + tonumber(size)
        if total > limit then
          error("archive expands beyond the " .. limit .. "-byte limit: " .. archive, 0)
        end
      end
    end
  else
    local verbose_cmd = gzipped and "tar -tvzf " or "tar -tvf "
    local verbose = util.exec_capture(verbose_cmd .. quote(archive) .. " 2>/dev/null") or ""
    for line in verbose:gmatch("[^\n]+") do
      local mode, size = line:match("^(%S+)%s+%S+%s+(%d+)%s+")
      if mode then
        local kind = mode:sub(1, 1)
        if kind ~= "-" and kind ~= "d" and kind ~= "l" then
          error("unsafe archive entry type '" .. kind .. "' in " .. archive, 0)
        end
        total = total + tonumber(size)
        if total > limit then
          error("archive expands beyond the " .. limit .. "-byte limit: " .. archive, 0)
        end
      end
    end
  end

  local seen = {}
  for entry in listing:gmatch("[^\n]+") do
    local normalized = entry:gsub("^%./", "")
    if normalized:sub(1, 1) == "/" or normalized == ".."
       or normalized:find("^%.%./") or normalized:find("/%.%./") or normalized:find("/%.%.$") then
      error("unsafe archive entry '" .. entry .. "' in " .. archive, 0)
    end
    if seen[normalized] then
      error("duplicate archive entry '" .. entry .. "' in " .. archive, 0)
    end
    seen[normalized] = true
  end
  util.mkdir_p(dest)
  if zipped then
    if not util.exec(extract_cmd .. quote(archive) .. " -d " .. quote(dest)) then
      error("cannot extract " .. archive, 0)
    end
  elseif not util.exec(extract_cmd .. quote(archive) .. " -C " .. quote(dest) .. " --no-same-owner") then
    error("cannot extract " .. archive, 0)
  end
  -- reject symlinks escaping the destination
  local links = util.exec_capture("find " .. quote(dest) .. " -type l -print 2>/dev/null")
  for link in (links or ""):gmatch("[^\n]+") do
    local target = util.exec_capture("readlink -f " .. quote(link))
    target = util.trim(target or "")
    local abs_dest = util.trim(util.exec_capture("cd " .. quote(dest) .. " && pwd -P") or dest)
    -- Path boundary, not string prefix: sibling "pkg-evil" is outside "pkg".
    if target == "" or (target ~= abs_dest and target:sub(1, #abs_dest + 1) ~= abs_dest .. "/") then
      error("unsafe symlink in archive: " .. link .. " -> " .. target, 0)
    end
  end
end

local function find_manifest_root(dir)
  if util.exists(util.join(dir, "luamake.pkg")) then return dir end
  local out = util.exec_capture("find " .. quote(dir) .. " -mindepth 2 -maxdepth 2 -name luamake.pkg 2>/dev/null")
  local found = out and out:match("([^\n]+)")
  if found then return util.dirname(found) end
  return dir
end

--- Source root of an extracted archive: descend through a single wrapper
-- directory (GitHub archives embed <name>-<version>/).
local function source_root(dir)
  for _ = 1, 4 do
    local out = util.exec_capture("ls -A " .. quote(dir) .. " 2>/dev/null") or ""
    local entries = {}
    for line in out:gmatch("[^\n]+") do entries[#entries + 1] = line end
    if #entries == 1 and util.is_dir(util.join(dir, entries[1])) then
      dir = util.join(dir, entries[1])
    else
      break
    end
  end
  return dir
end

--- Root that guards a removal: the project, or the configured shared cache
-- when the path lives there.
local function removal_root(project, path)
  if util.relative(project.rootdir, path):sub(1, 2) ~= ".." then return project.rootdir end
  local cache = M.cache_root(project)
  if util.relative(cache, path):sub(1, 2) ~= ".." then return cache end
  return project.rootdir
end

local function install_dir_package(project, pkg, dest)
  util.remove_all(dest, removal_root(project, dest))
  util.mkdir_p(dest)
  if not util.exec("cp -R " .. quote(pkg.path) .. "/. " .. quote(dest) .. "/") then
    error("cannot copy package " .. pkg.path, 0)
  end
  local hash = M.hash_dir(dest)
  write_meta(dest, pkg, hash)
  pkg.sha256 = hash
  pkg.dir = dest
end

local function install_archive_package(project, pkg, dest, opts)
  local archive
  if pkg.url and pkg.url:match("^https?://") then
    archive = M.download(project, pkg.url, opts)
  else
    archive = pkg.url
    if not util.exists(archive) then
      error("package archive not found: " .. tostring(archive), 0)
    end
  end
  local hash = sha256.sha256_file(archive)
  if pkg.sha256 and pkg.sha256 ~= "" and hash ~= pkg.sha256 then
    error("integrity check failed for " .. pkg.name .. " " .. pkg.version
      .. ": expected " .. pkg.sha256 .. ", got " .. hash, 0)
  end
  pkg.sha256 = hash
  local tmp = dest .. ".tmp"
  util.remove_all(tmp, removal_root(project, tmp))
  M.extract(archive, tmp)
  local root = find_manifest_root(tmp)
  util.remove_all(dest, removal_root(project, dest))
  if root ~= tmp then
    util.mkdir_p(dest)
    if not util.exec("cp -R " .. quote(root) .. "/. " .. quote(dest) .. "/") then
      error("cannot install package " .. pkg.name, 0)
    end
    util.remove_all(tmp, removal_root(project, tmp))
  else
    os.rename(tmp, dest)
  end
  write_meta(dest, pkg, hash)
  pkg.dir = dest
end

-- ---------------------------------------------------------------------------
-- source builds (Xmake-style package definitions)
-- ---------------------------------------------------------------------------

local function package_configs(project, pkg)
  local configs = {}
  local def = pkg.def
  for name, spec in pairs(def and def.configs or {}) do
    if spec.default ~= nil then configs[name] = spec.default end
  end
  for name, value in pairs(pkg.configs or {}) do configs[name] = value end
  configs.mode = project:mode()
  return configs
end

local function serialize_value(value, indent)
  indent = indent or ""
  if type(value) == "string" then return string.format("%q", value) end
  if type(value) == "number" or type(value) == "boolean" then return tostring(value) end
  if type(value) == "table" then
    local parts = { "{" }
    local keys = {}
    for k in pairs(value) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, key in ipairs(keys) do
      parts[#parts + 1] = indent .. "  [" .. serialize_value(key) .. "] = "
        .. serialize_value(value[key], indent .. "  ") .. ","
    end
    parts[#parts + 1] = indent .. "}"
    return table.concat(parts, "\n")
  end
  return "nil"
end

--- The version Xmake substitutes into a URL: "xorg:2023.2" is the hash
-- namespace plus the real version, and the URL takes only "2023.2".
local function version_base(pkg)
  local version = tostring(pkg.version)
  local prefix, rest = version:match("^([%w%.%-_]+):(.+)$")
  if prefix and (pkg.def and pkg.def.versions or {})[version] then return rest end
  return version
end

--- Every archive URL of the package with its expected SHA-256, in the order
-- Xmake declares them. A dead mirror must not hide the next URL of the same
-- package (util-macros lists a dead mirror before x.org).
function M.archive_urls(pkg)
  local out = {}
  local versions = pkg.def and pkg.def.versions or {}
  local base = version_base(pkg)
  for _, raw in ipairs(pkg.def and pkg.def.urls or {}) do
    local template, alias = raw, nil
    local version = base
    if type(raw) == "table" then
      template = raw.url or raw[1]
      alias = raw.alias
      if type(raw.version) == "function" then
        local ok, transformed = pcall(raw.version,
          require("luamake.pkgdef").version_object(version))
        if ok and transformed then version = tostring(transformed) end
      end
    end
    local vars = { version = version, plat = require("luamake.toolchain").os(),
      arch = require("luamake.toolchain").arch() }
    local url = require("luamake.pkgdef").substitute(template, vars)
    if not url:match("%.git$") and (url:match("^https?://") or url:match("^file://")
      or util.is_absolute(url)) then
      out[#out + 1] = {
        url = url,
        hash = alias and versions[alias .. ":" .. base] or versions[base],
      }
    end
  end
  return out
end

--- URL and expected SHA-256 for the package's archive, paired by alias.
-- Xmake namespaces versions per URL alias ("cmake:1.93.0"); a URL with an
-- alias must be checked against that alias' hash, never another URL's.
function M.archive_url_and_hash(pkg)
  local urls = pkg.def and pkg.def.urls or {}
  local versions = pkg.def and pkg.def.versions or {}
  local base = version_base(pkg)
  local plain
  local git_url
  for _, raw in ipairs(urls) do
    local template = raw
    local alias
    local version = base
    if type(raw) == "table" then
      template = raw.url or raw[1]
      alias = raw.alias
      if type(raw.version) == "function" then
        local ok, transformed = pcall(raw.version,
          require("luamake.pkgdef").version_object(version))
        if ok and transformed then version = tostring(transformed) end
      end
    end
    local vars = { version = version, plat = require("luamake.toolchain").os(),
      arch = require("luamake.toolchain").arch() }
    local url = require("luamake.pkgdef").substitute(template, vars)
    local hash = alias and versions[alias .. ":" .. base] or versions[base]
    if url:match("%.git$") then
      -- git sources are pinned by commit, not by archive hash
      git_url = git_url or url
    elseif url:match("^https?://") or url:match("^file://") or util.is_absolute(url) then
      if hash then return url, hash end
      plain = plain or { url = url }
    end
  end
  if plain then return plain.url, versions[base] end
  return git_url, nil
end

--- First archive URL only (kept for callers that just need the location).
function M.first_archive_url(pkg)
  return (M.archive_url_and_hash(pkg))
end

--- Scan an install prefix for headers and libraries a consumer needs.
local function export_from_prefix(prefix, def)
  local export = {
    includedirs = {}, linkdirs = {}, links = {}, defines = {}, cflags = {},
  }
  local inc = util.join(prefix, "include")
  if util.is_dir(inc) then export.includedirs[#export.includedirs + 1] = "include" end
  local libdirs = {}
  for _, dir in ipairs(list_subdirs(prefix)) do
    if dir == "lib" or dir == "lib64" or dir == "bin" then
      local path = util.join(prefix, dir)
      libdirs[#libdirs + 1] = path
      local libs = util.exec_capture("find " .. quote(path) .. " -maxdepth 1 -type f "
        .. "\\( -name 'lib*.a' -o -name 'lib*.so' -o -name 'lib*.so.*' -o -name 'lib*.dylib' \\) "
        .. "-printf '%f\\n' 2>/dev/null | sort") or ""
      for line in libs:gmatch("[^\n]+") do
        local name = line:match("^lib(.+)$") or line
        name = name:gsub("%.so.*$", ""):gsub("%.a$", ""):gsub("%.dylib$", "")
        if name ~= "" then export.links[#export.links + 1] = name end
      end
    end
  end
  for _, dir in ipairs(libdirs) do
    if util.is_dir(dir) then export.linkdirs[#export.linkdirs + 1] = util.relative(prefix, dir) end
  end
  local exports = def and def.exports or {}
  for _, field in ipairs({ "includedirs", "linkdirs", "links", "defines", "cflags", "syslinks" }) do
    for _, value in ipairs(exports[field] or {}) do
      local list = export[field == "syslinks" and "links" or field]
      local exists = false
      for _, current in ipairs(list) do if current == value then exists = true end end
      if not exists then list[#list + 1] = value end
    end
  end
  return export
end

local function is_git_url(url)
  return url:match("%.git$") ~= nil or url:match("^git://") ~= nil
    or url:match("^git@") ~= nil or url:match("^ssh://") ~= nil
end
M.is_git_url = is_git_url

--- Ref to check out for a git-sourced package: a commit pinned by the
-- lockfile, else the value add_versions() recorded (tag/commit), else the
-- package version itself.
local function git_ref(pkg)
  if pkg.git_default_branch then return nil end
  if pkg.git_commit and pkg.git_commit ~= "" then return pkg.git_commit end
  local versions = pkg.def and pkg.def.versions or {}
  return versions[pkg.version] or pkg.version
end

local function install_source_package(project, pkg, dest, opts)
  local def = pkg.def
  local url, expected_hash = M.archive_url_and_hash(pkg)
  if not url then error("package " .. pkg.name .. " has no installable URL", 0) end

  local hash
  local workdir = dest .. ".src"
  util.remove_all(workdir, removal_root(project, workdir))
  if is_git_url(url) then
    if opts.offline then
      error("package " .. pkg.name .. ": git source not cached and offline: " .. url, 0)
    end
    local ref = git_ref(pkg)
    log.step("cloning " .. url .. " at " .. tostring(ref))
    if not util.exec("git clone --quiet " .. quote(url) .. " " .. quote(workdir)) then
      error("package " .. pkg.name .. ": git clone failed: " .. url, 0)
    end
    if ref and ref ~= "" then
      if not util.exec("cd " .. quote(workdir) .. " && git checkout --quiet " .. quote(ref)) then
        error("package " .. pkg.name .. ": git ref not found: " .. tostring(ref), 0)
      end
    end
    pkg.git_commit = util.trim(
      util.exec_capture("git -C " .. quote(workdir) .. " rev-parse HEAD") or "")
    if pkg.git_commit == "" then
      error("package " .. pkg.name .. ": cannot resolve the git commit", 0)
    end
    hash = pkg.git_commit
  else
    local archive
    if url:match("^https?://") then
      -- Try every declared archive URL, not just the first: a dead mirror is
      -- a download failure, not a package that cannot be built.
      local errors = {}
      for _, candidate in ipairs(M.archive_urls(pkg)) do
        if candidate.url:match("^https?://") then
          local ok, result = pcall(M.download, project, candidate.url, opts)
          if ok then
            archive, url = result, candidate.url
            expected_hash = candidate.hash or expected_hash
            break
          end
          errors[#errors + 1] = candidate.url .. ": " .. tostring(result):gsub("%s+$", "")
        end
      end
      if not archive then
        error("package " .. pkg.name .. ": every URL failed:\n  "
          .. table.concat(errors, "\n  "), 0)
      end
    else
      archive = url:match("^file://(.*)$") or url
      if not util.exists(archive) then error("package archive not found: " .. archive, 0) end
    end
    hash = sha256.sha256_file(archive)
    local want = expected_hash or pkg.sha256
    if want and want ~= "" and hash ~= want then
      error("integrity check failed for " .. pkg.name .. " " .. pkg.version
        .. ": expected " .. want .. ", got " .. hash, 0)
    end
    pkg.sha256 = hash

    util.mkdir_p(workdir)
    M.extract(archive, workdir)
  end
  local srcdir = source_root(workdir)

  util.remove_all(dest, removal_root(project, dest))
  util.mkdir_p(dest)
  local absdest = util.absolute(dest)
  local configs = package_configs(project, pkg)
  local configs_path = absdest .. ".configs.lua"
  util.write_file(configs_path, "return " .. serialize_value(configs) .. "\n")
  local deps_path = absdest .. ".deps.lua"
  util.write_file(deps_path, "return " .. serialize_value(pkg._dep_manifests or {}) .. "\n")
  local result_path = absdest .. ".result.lua"

  local env = {
    LUAMAKE_PKG_ROOT = util.absolute(project.rootdir),
    LUAMAKE_PKG_PREFIX = absdest,
    LUAMAKE_PKG_VERSION = pkg.version,
    LUAMAKE_PKG_CONFIGS = configs_path,
    LUAMAKE_PKG_DEPS = deps_path,
    LUAMAKE_PKG_RESULT = result_path,
    LUAMAKE_PKG_MODE = project:mode(),
  }
  if pkg.def_path then
    env.LUAMAKE_PKG_DEF = util.absolute(pkg.def_path)
  else
    env.LUAMAKE_PKG_NAME = pkg.name
  end
  local assignments = {}
  for key, value in pairs(env) do assignments[#assignments + 1] = key .. "=" .. quote(value) end
  table.sort(assignments)
  local driver = util.absolute(INSTALL_DRIVER)
  log.step("building " .. pkg.name .. " " .. pkg.version .. " from source")
  local log_path = absdest .. ".log"
  local cmd = "cd " .. quote(util.absolute(srcdir)) .. " && "
    .. table.concat(assignments, " ") .. " "
    .. util.lua_runner() .. " " .. quote(driver)
    .. " > " .. quote(log_path) .. " 2>&1"
  if not util.exec(cmd) then
    local out = util.read_file(log_path) or ""
    error("package " .. pkg.name .. " " .. pkg.version .. " failed to build:\n"
      .. out:sub(-4000), 0)
  end
  local result = util.read_file(result_path)
  pkg.engines = {}
  if result then
    -- The install driver's result is serialized data, never a script.
    local value = require("luamake.evaluator").load_data(result, "@result")
    if value then pkg.engines = value.engines end
  end

  local export = export_from_prefix(dest, def)
  local lines = { "return {" }
  for _, field in ipairs({ "includedirs", "linkdirs", "links", "defines", "cflags" }) do
    local parts = {}
    for _, value in ipairs(export[field]) do parts[#parts + 1] = string.format("%q", value) end
    lines[#lines + 1] = "  " .. field .. " = { " .. table.concat(parts, ", ") .. " },"
  end
  lines[#lines + 1] = "}"
  util.write_file(util.join(dest, ".luamake-export"), table.concat(lines, "\n") .. "\n")
  write_meta(dest, pkg, is_git_url(url) and nil or hash)
  pkg.dir = dest
  util.remove_all(workdir, removal_root(project, workdir))
  os.remove(configs_path)
  os.remove(result_path)
end

--- Install one resolved package (cached by content hash).
function M.install(project, pkg, opts)
  opts = opts or {}
  if pkg.kind == "system" then
    pkg.dir = ""
    return pkg
  end
  local dest = M.package_dir(project, pkg)
  local function satisfied()
    local meta = read_meta(dest)
    return meta and meta.version == pkg.version
      and (not pkg.sha256 or pkg.sha256 == "" or meta.sha256 == pkg.sha256)
      and (not pkg.git_commit or pkg.git_commit == "" or meta.git_commit == pkg.git_commit)
  end
  local function adopt()
    local meta = read_meta(dest)
    pkg.dir = dest
    pkg.sha256 = meta and meta.sha256 or pkg.sha256
    pkg.git_commit = meta and meta.git_commit or pkg.git_commit
    return pkg
  end
  if satisfied() then return adopt() end
  -- Two projects can share a cache (LUAMAKE_PACKAGE_CACHE): serialize the
  -- writers so one never observes another's half-extracted package.
  local release = cache_lock(project, "install:" .. dest)
  local ok, err = pcall(function()
    if satisfied() then return end -- a peer installed it while we waited
    log.step("installing " .. pkg.name .. " " .. pkg.version)
    if pkg.kind == "dir" then
      install_dir_package(project, pkg, dest)
    elseif pkg.kind == "source" then
      install_source_package(project, pkg, dest, opts)
    else
      install_archive_package(project, pkg, dest, opts)
    end
    log.ok("installed " .. pkg.name .. " " .. pkg.version)
  end)
  release()
  if not ok then error(err, 0) end
  return adopt()
end

-- ---------------------------------------------------------------------------
-- manifests
-- ---------------------------------------------------------------------------

local function package_dir_of(project, pkg)
  return pkg.dir or M.package_dir(project, pkg)
end

--- Read an installed package manifest (luamake.pkg, generated export, or
-- the system-package table).
function M.manifest(project, pkg)
  if pkg.manifest then
    return pkg.manifest
  end
  local dir = package_dir_of(project, pkg)
  local manifest = {}
  local path = util.join(dir, "luamake.pkg")
  if util.exists(path) then
    manifest = load_lua_file(path, {}) or {}
  end
  local export_path = util.join(dir, ".luamake-export")
  if util.exists(export_path) then
    local export = load_lua_file(export_path, {}) or {}
    for field, list in pairs(export) do
      manifest[field] = manifest[field] or {}
      for _, value in ipairs(list) do manifest[field][#manifest[field] + 1] = value end
    end
  end
  if not util.exists(path) and not util.exists(export_path) then
    manifest = { name = pkg.name, version = pkg.version, includedirs = { "." } }
  end
  manifest.name = manifest.name or pkg.name
  manifest.version = manifest.version or pkg.version
  return manifest
end

-- ---------------------------------------------------------------------------
-- resolution
-- ---------------------------------------------------------------------------

--- Normalize a requirement (string "name constraint" or a table) into
-- { name, constraint, configs, optional, system }.
function M.normalize_requirement(req)
  if type(req) == "string" then
    local name, constraint = M.parse_requirement(req)
    return { name = name, constraint = constraint }
  end
  if type(req) == "table" then
    if req.name then
      return {
        name = req.name,
        constraint = req.constraint or "*",
        configs = req.configs,
        optional = req.optional,
        system = req.system,
      }
    end
    -- add_requires({ "foo", "bar" }) passed a plain list
    local list = {}
    for _, sub in ipairs(req) do list[#list + 1] = M.normalize_requirement(sub) end
    return list
  end
  error("invalid requirement: " .. tostring(req), 0)
end

function M.parse_requirement(req)
  local name, constraint = tostring(req):match("^([%w_%-%.]+)%s*(.-)%s*$")
  if not name then return nil end
  return name, constraint ~= "" and constraint or "*"
end

local function requirement_deps(cand)
  local deps = {}
  for _, dep in ipairs(cand.deps or {}) do
    if type(dep) == "table" then
      if dep.name then
        deps[#deps + 1] = {
          name = dep.name,
          constraint = dep.constraint or dep.version,
          configs = dep.configs,
          optional = dep.optional,
        }
      end
    else
      deps[#deps + 1] = dep
    end
  end
  return deps
end

local function manifest_deps(manifest)
  local deps = {}
  for _, dep in ipairs(manifest.deps or {}) do deps[#deps + 1] = dep end
  return deps
end

--- Dependencies of a candidate without installing it.
-- on_load() may add dependencies (sol2 constrains lua to 5.4) and Xmake runs
-- it while resolving. It is a pure description hook here, cached per candidate
-- and config set because the resolver backtracks over the same candidate.
local on_load_cache = {}
local function on_load_deps(project, cand)
  local def = cand.def
  if not (def and def.hooks and def.hooks.load) then return {} end
  local names = {}
  for name, value in pairs(cand.configs or {}) do
    names[#names + 1] = name .. "=" .. tostring(value)
  end
  table.sort(names)
  -- The definition identity matters: inline definitions have no path, and two
  -- packages with the same name and version must not share a cached hook.
  local key = table.concat({ tostring(cand.def_path or cand.def), tostring(cand.version),
    table.concat(names, ",") }, "|")
  if on_load_cache[key] then return on_load_cache[key] end
  local pkg = require("luamake.pkgdef").new_package(def, "", cand.version,
    cand.configs or {}, { mode = project:mode() })
  local ok, err = pcall(def.hooks.load, pkg)
  if not ok then
    log.warn("on_load failed for " .. tostring(def.name) .. ": " .. tostring(err))
    on_load_cache[key] = {}
  else
    on_load_cache[key] = (pkg._added and pkg._added.deps) or {}
  end
  return on_load_cache[key]
end

local function candidate_deps(project, cand)
  if cand.kind == "dir" then
    local path = util.join(cand.path, "luamake.pkg")
    if util.exists(path) then
      local manifest = load_lua_file(path, {}) or {}
      return manifest_deps(manifest)
    end
    return {}
  elseif cand.kind == "source" then
    local deps = requirement_deps(cand)
    for _, dep in ipairs(on_load_deps(project, cand)) do deps[#deps + 1] = dep end
    return deps
  elseif cand.kind == "archive" then
    return requirement_deps(cand)
  end
  return {}
end

local BUILD_TOOLS = {
  cmake = "cmake", ninja = "ninja", make = "make", meson = "meson",
  autoconf = "autoconf", automake = "automake", ["pkg-config"] = "pkg-config",
  m4 = "m4", gcc = "gcc", clang = "clang",
}

--- Language runtimes whose headers/libs are part of the host ABI: using the
-- installed one is both faster and ABI-correct (the extension links against
-- the host interpreter anyway). Everything else follows Xmake order (repo
-- first, system only when nothing else is available or system=true).
local HOST_RUNTIME = { python = true }

local function candidates_for(project, name, opts)
  local list = {}
  if HOST_RUNTIME[name] then
    local system = system_candidate(name)
    if system then return { system } end
  end
  for _, repo in ipairs(project.repositories or {}) do
    local kind, path = repo_kind(repo.url)
    for _, cand in ipairs(repo_candidates(project, { url = repo.url, kind = kind, path = path }, name, opts)) do
      list[#list + 1] = cand
    end
  end
  -- Xmake ext sources: a package already installed on the system is a valid
  -- candidate (raylib's X11 packages declare pkgconfig:: entries).
  local definition = definition_for(project, name)
  if definition then
    for _, ext in ipairs(definition.ext_sources or {}) do
      local kind, extname = tostring(ext):match("^(%w+)::(.+)$")
      if kind == "pkgconfig" then
        local system = system_candidate(extname)
        if system then list[#list + 1] = system end
      end
    end
  end
  -- Package definitions declared inline in xmake.lua (package("x") ...
  -- package_end()) or already loaded from a project script.
  local def = (project.package_defs or {})[name]
  if def then
    for version, hash in pairs(def.versions or {}) do
      list[#list + 1] = {
        name = name, version = version, kind = "source", def = def,
        sha256 = hash, source = "project", deps = def.deps,
      }
    end
  end
  if #list == 0 or opts.system then
    local system = system_candidate(name)
    if system then list[#list + 1] = system end
  end
  table.sort(list, function(a, b)
    local va, vb = semver.valid(a.version), semver.valid(b.version)
    if va and vb then return semver.compare(a.version, b.version) > 0 end
    if va then return true end
    if vb then return false end
    return tostring(a.version) > tostring(b.version)
  end)
  if opts.prefer_system then
    -- A system package already installed (pkg-config/host runtime) is
    -- preferred over rebuilding the whole dependency chain from source.
    local system = system_candidate(name)
    if system then
      for index, cand in ipairs(list) do
        if cand.kind == "system" then table.remove(list, index); break end
      end
      table.insert(list, 1, system)
    end
  end
  return list
end

local candidate_errors = {}

local function safe_candidates_for(project, name, opts)
  local ok, result = pcall(candidates_for, project, name, opts)
  if ok then return result end
  candidate_errors[name] = tostring(result)
  return {}
end

local function satisfies_all(version, constraints)
  for _, constraint in ipairs(constraints) do
    if not semver.satisfies(version, constraint) then return false end
  end
  return true
end

local function copy_constraints(map)
  local out = {}
  for name, entry in pairs(map) do
    local copy = { list = {}, by = {}, configs = {}, optional = entry.optional, required = entry.required }
    for index, constraint in ipairs(entry.list) do
      copy.list[index] = constraint
      copy.by[index] = entry.by and entry.by[index]
    end
    for key, value in pairs(entry.configs) do copy.configs[key] = value end
    out[name] = copy
  end
  return out
end

local function copy_map(map)
  local out = {}
  for key, value in pairs(map) do out[key] = value end
  return out
end

local function debug_resolution(...)
  if os.getenv("LUAMAKE_RESOLVE_DEBUG") then
    print("[resolve] " .. table.concat({ ... }, " "))
  end
end

--- One resolution attempt. `seeded` holds constraints learned from an earlier
-- attempt (name -> constraint list). Returns the ordered solution, or nil plus
-- the error, and the constraints whose conflicts were recorded.
local function solve_graph(project, requirements, lock, opts, seeded)
  candidate_errors = {}
  local constraints = {} -- name -> { list = {constraint...}, configs = {}, optional = bool }
  local resolved = {}
  local order = {}
  local conflict_notes, notes_seen = {}, {}
  -- Constraints that could not be met by an already selected package. They are
  -- the feedback of the next attempt.
  local conflict_requests = {}
  -- Every constraint ever pushed, never restored by backtracking: it explains
  -- a failed resolution even when no single branch held all of them.
  local constraint_history = {}

  local function remember(name, constraint, by)
    constraint = constraint or "*"
    local list = constraint_history[name]
    if not list then list = {}; constraint_history[name] = list end
    for _, existing in ipairs(list) do
      if existing.constraint == constraint then return end
    end
    list[#list + 1] = { constraint = constraint, by = by or "project" }
  end

  local function push(req)
    local name = req.name
    if not name or name == "" then error("invalid requirement: " .. tostring(req), 0) end
    remember(name, req.constraint, req.from)
    local entry = constraints[name]
    if not entry then
      entry = { list = {}, by = {}, configs = {}, optional = req.optional }
      constraints[name] = entry
    end
    entry.list[#entry.list + 1] = req.constraint or "*"
    entry.by[#entry.by + 1] = req.from or "project"
    for key, value in pairs(req.configs or {}) do entry.configs[key] = value end
    -- Optional is per requirement, not per name: a hard requirement of the
    -- same package (from another dependency) must never be dropped silently.
    if req.optional then
      if not entry.required then entry.optional = true end
    else
      entry.required = true
      entry.optional = false
    end
    -- A package resolved as "optional and missing" must be re-resolved once a
    -- hard requirement appears: reject this branch so backtracking retries.
    if resolved[name] and resolved[name].kind == "optional" and entry.required then
      return false
    end
    if resolved[name] and not satisfies_all(resolved[name].version, entry.list) then
      -- Kept across backtracking: it explains why the search failed, and it is
      -- the feedback the next attempt uses to revise this choice.
      local note = string.format("%s %s is selected but %s is required",
        name, resolved[name].version, table.concat(entry.list, " and "))
      if not notes_seen[note] then
        notes_seen[note] = true
        conflict_notes[#conflict_notes + 1] = note
      end
      local list = conflict_requests[name] or {}
      for _, constraint in ipairs(entry.list) do
        local seen = false
        for _, existing in ipairs(list) do if existing == constraint then seen = true end end
        if not seen then list[#list + 1] = constraint end
      end
      conflict_requests[name] = list
      return false
    end
    -- A later requirement may ask for configs the selection was not made with
    -- (inja asks for nlohmann_json with cmake = true). Merging keeps the union;
    -- packages are installed after resolution, so the configs still apply.
    if resolved[name] then
      resolved[name].configs = resolved[name].configs or {}
      for key, value in pairs(req.configs or {}) do resolved[name].configs[key] = value end
    end
    return true
  end

  for _, req in ipairs(requirements) do
    if not push(req) then return nil, "version conflict for '" .. req.name .. "'" end
  end
  -- Constraints learned from a previous attempt: the packages they name are
  -- resolved under the full requirement intersection from the start.
  local seeded_names = {}
  for name, list in pairs(seeded or {}) do seeded_names[#seeded_names + 1] = name end
  table.sort(seeded_names)
  for _, name in ipairs(seeded_names) do
    for _, constraint in ipairs(seeded[name]) do
      if not push({ name = name, constraint = constraint, from = "learned from a conflict" }) then
        return nil, "version conflict for '" .. name .. "'"
      end
    end
  end

  local function unresolved_name()
    local best, best_count
    for name in pairs(constraints) do
      if not resolved[name] then
        local count = #safe_candidates_for(project, name, opts)
        -- Deterministic tie-break: the declaration order and pairs() must not
        -- change which package is chosen first.
        if not best or count < best_count or (count == best_count and name < best) then
          best, best_count = name, count
        end
      end
    end
    return best
  end

  local function search()
    local name = unresolved_name()
    if not name then return true end
    local entry = constraints[name]
    local candidates = safe_candidates_for(project, name, opts)
    -- Prefer the locked version when it still satisfies everything.
    if lock and lock[name] then
      for index, cand in ipairs(candidates) do
        if cand.version == lock[name].version and satisfies_all(cand.version, entry.list) then
          -- The lockfile pins the exact git commit when the source is a repo.
          if lock[name].git_commit and lock[name].git_commit ~= "" then
            cand.git_commit = lock[name].git_commit
          end
          table.remove(candidates, index)
          table.insert(candidates, 1, cand)
          break
        end
      end
    end
    if #candidates == 0 and entry.optional then
      resolved[name] = { name = name, version = "0.0.0", kind = "optional", optional = true }
      if search() then
        order[#order + 1] = name
        return true
      end
      resolved[name] = nil
      return false
    end
    for _, cand in ipairs(candidates) do
      if satisfies_all(cand.version, entry.list) then
        local saved_constraints = copy_constraints(constraints)
        local saved_resolved = copy_map(resolved)
        local configs = {}
        for key, value in pairs(entry.configs) do configs[key] = value end
        cand.configs = configs
        resolved[name] = cand
        cand.dep_names = {}
        local ok = true
        for _, dep in ipairs(candidate_deps(project, cand)) do
          local dep_req = M.normalize_requirement(dep)
          if type(dep_req) == "table" and dep_req.name then
            -- Who asks for it: the diagnostics name both sides of a conflict.
            dep_req.from = cand.name .. " " .. tostring(cand.version)
            -- Build-tool dependencies are provided by the host when present.
            local tool = BUILD_TOOLS[dep_req.name]
            if tool and util.exec("command -v " .. tool .. " >/dev/null 2>&1") then
              -- satisfied by the environment, nothing to resolve
            elseif not push(dep_req) then
              ok = false
              break
            else
              cand.dep_names[#cand.dep_names + 1] = dep_req.name
            end
          end
        end
        if ok and search() then
          order[#order + 1] = name
          return true
        end
        constraints = saved_constraints
        resolved = saved_resolved
      end
    end
    return false
  end

  local ok = search()
  if not ok then
    local missing = {}
    for name, entry in pairs(constraints) do
      if not resolved[name] then
        local parts = {}
        for index, constraint in ipairs(entry.list) do
          local by = entry.by and entry.by[index]
          parts[#parts + 1] = constraint .. (by and (" (" .. by .. ")") or "")
        end
        missing[#missing + 1] = name .. " (" .. table.concat(parts, ", ") .. ")"
      end
    end
    table.sort(missing)
    local details = {}
    for name in pairs(constraints) do
      if candidate_errors[name] then
        details[#details + 1] = name .. ": " .. candidate_errors[name]
      end
    end
    table.sort(details)
    -- Name the likely cause: a package whose seen constraints no available
    -- version can satisfy (heuristic across attempts, only on failure). Every
    -- constraint carries the package (or "project") that asked for it.
    local conflicts = {}
    for name, list in pairs(constraint_history) do
      if #list > 1 then
        local versions = {}
        for _, cand in ipairs(safe_candidates_for(project, name, opts)) do
          versions[#versions + 1] = cand.version
        end
        local satisfiable = false
        for _, version in ipairs(versions) do
          local all = true
          for _, item in ipairs(list) do
            if not semver.satisfies(version, item.constraint) then all = false; break end
          end
          if all then satisfiable = true; break end
        end
        if not satisfiable then
          local parts = {}
          for _, item in ipairs(list) do
            parts[#parts + 1] = item.constraint .. " (" .. item.by .. ")"
          end
          conflicts[#conflicts + 1] = string.format(
            "version conflict for %s: %s; available %s",
            name, table.concat(parts, " and "),
            #versions > 0 and table.concat(versions, ", ") or "none")
        end
      end
    end
    for _, note in ipairs(conflict_notes) do conflicts[#conflicts + 1] = note end
    table.sort(conflicts)
    return nil, "cannot resolve package "
      .. (#missing > 0 and table.concat(missing, "; ") or "graph")
      .. (#details > 0 and ("\n  " .. table.concat(details, "\n  ")) or "")
      .. (#conflicts > 0 and ("\n  " .. table.concat(conflicts, "\n  ")) or "")
      .. (opts.offline and " in offline mode" or "")
  end
  local list = {}
  for _, name in ipairs(order) do
    if resolved[name] and resolved[name].kind ~= "optional" then list[#list + 1] = resolved[name] end
  end
  -- order contains dependencies before dependents (post-order)
  return list, nil, conflict_requests
end

--- Check a complete solution against every hard requirement: the root
-- requirements and every dependency of every selected package (an absent
-- optional dependency is allowed, as is a build tool the host provides). The
-- resolver never reports a solution that fails this check.
local function solution_is_valid(project, requirements, solution)
  local by_name = {}
  for _, pkg in ipairs(solution) do by_name[pkg.name] = pkg end
  local function satisfied(req)
    local pkg = by_name[req.name]
    if not pkg then return req.optional == true end
    return semver.satisfies(pkg.version, req.constraint or "*")
  end
  for _, req in ipairs(requirements) do
    if not satisfied(req) then
      local pkg = by_name[req.name]
      return false, string.format("%s %s does not satisfy %s",
        req.name, pkg and tostring(pkg.version) or "(missing)", req.constraint or "*")
    end
  end
  for _, pkg in ipairs(solution) do
    for _, dep in ipairs(candidate_deps(project, pkg)) do
      local req = M.normalize_requirement(dep)
      if type(req) == "table" and req.name then
        local tool = BUILD_TOOLS[req.name]
        local provided = tool and util.exec("command -v " .. tool .. " >/dev/null 2>&1")
        if not provided and not satisfied(req) then
          return false, string.format("%s %s requires %s %s",
            pkg.name, tostring(pkg.version), req.name, req.constraint or "*")
        end
      end
    end
  end
  return true
end

--- Resolve with reconsideration. A constraint that conflicted with an already
-- selected package becomes a forced constraint and the search restarts, so a
-- later requirement can revise an earlier choice (sol2 needs Lua 5.4 after
-- Lua 5.5 was selected). When the forced constraints cannot all be satisfied,
-- the last complete solution is kept with a warning: it is valid, just not the
-- preferred assignment.
function M.resolve_graph(project, requirements, lock, opts)
  local learned = {}
  local last
  for attempt = 1, 8 do
    local solution, err, conflicts = solve_graph(project, requirements, lock, opts, learned)
    if solution then last = solution end
    if os.getenv("LUAMAKE_RESOLVE_DEBUG") then
      local parts = {}
      for _, pkg in ipairs(solution or {}) do parts[#parts + 1] = pkg.name .. "=" .. tostring(pkg.version) end
      debug_resolution("attempt", tostring(attempt), table.concat(parts, " "))
      for name, list in pairs(conflicts or {}) do
        debug_resolution("conflict", name, table.concat(list, ","))
      end
    end
    if not solution then
      if last then
        local valid, why = solution_is_valid(project, requirements, last)
        if valid then
          log.warn("package resolution: the preferred constraints cannot all be met; "
            .. "keeping a valid solution")
          return last
        end
        return nil, (err or "cannot resolve package")
          .. "\n  the kept solution is not valid: " .. tostring(why)
      end
      return nil, err
    end
    local forced = false
    local names = {}
    for name in pairs(conflicts or {}) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
      learned[name] = learned[name] or {}
      for _, constraint in ipairs(conflicts[name]) do
        local seen = false
        for _, existing in ipairs(learned[name]) do
          if existing == constraint then seen = true end
        end
        if not seen then
          learned[name][#learned[name] + 1] = constraint
          forced = true
        end
      end
    end
    if not forced then
      local valid, why = solution_is_valid(project, requirements, solution)
      if valid then return solution end
      return nil, "package resolution produced an invalid solution: " .. tostring(why)
    end
  end
  if last then
    local valid, why = solution_is_valid(project, requirements, last)
    if valid then return last end
    return nil, "package resolution: the kept solution is not valid: " .. tostring(why)
  end
  return nil, "package resolution did not converge"
end

--- Public invariant: a resolved list satisfies the root requirements and the
-- dependencies of every selected package. Returns true, or false plus the
-- first violation. Exposed so callers and tests can check what was returned.
function M.validate_graph(project, requirements, solution)
  return solution_is_valid(project, requirements, solution)
end

--- Collect requirements from the project and its targets.
function M.collect_requirements(project)
  local requirements = {}
  local required_names = {}
  for _, req in ipairs(project.requires or {}) do
    local normalized = M.normalize_requirement(req)
    if type(normalized) == "table" and normalized.name then
      requirements[#requirements + 1] = normalized
      required_names[normalized.name] = true
    elseif type(normalized) == "table" then
      for _, sub in ipairs(normalized) do
        requirements[#requirements + 1] = sub
        required_names[sub.name] = true
      end
    end
  end
  for _, target in ipairs(project.targets or {}) do
    for _, req in ipairs(target.packages or {}) do
      local normalized = M.normalize_requirement(req)
      -- Xmake: add_packages() only has an effect for a package that was
      -- declared with add_requires(); other names are ignored (tbox calls
      -- add_packages for every optional package).
      if type(normalized) == "table" and normalized.name and required_names[normalized.name] then
        requirements[#requirements + 1] = normalized
      end
    end
  end
  return requirements
end

--- Resolve add_requires()/project.requires, install packages and write the
-- lockfile. Returns the list of installed packages.
function M.resolve(project, opts)
  opts = opts or {}
  local requirements = M.collect_requirements(project)
  if #requirements == 0 then return {} end
  -- pkg update asks for a fresh resolution without losing the old lockfile
  -- if it fails: the file is only rewritten by a successful resolve.
  local lock = not opts.ignore_lock and M.read_lock(project) or nil
  local resolved, err = M.resolve_graph(project, requirements, lock, opts)
  if not resolved then error(err, 0) end
  -- Recipes read the install info of anything already in the graph
  -- (sol2 reads the lua include dirs with package:dep); install order is
  -- dependency-first, so earlier packages are installed when a later one runs.
  -- Paths are made absolute against the package prefix and the real library
  -- files are listed: recipes feed them straight to CMake's Find modules.
  local installed = {}
  for _, pkg in ipairs(resolved) do
    if next(installed) then
      local deps = {}
      for name, manifest in pairs(installed) do deps[name] = manifest end
      pkg._dep_manifests = deps
    end
    M.install(project, pkg, opts)
    local manifest = M.manifest(project, pkg)
    if pkg.dir and pkg.dir ~= "" then
      local fixed = {}
      for key, value in pairs(manifest) do fixed[key] = value end
      fixed.prefix = pkg.dir
      for _, field in ipairs({ "includedirs", "sysincludedirs", "linkdirs" }) do
        local list = {}
        for _, dir in ipairs(manifest[field] or {}) do
          list[#list + 1] = util.is_absolute(dir) and dir
            or util.absolute(util.join(pkg.dir, dir))
        end
        fixed[field] = list
      end
      local libfiles = {}
      for _, link in ipairs(manifest.links or {}) do
        for _, dir in ipairs(fixed.linkdirs or {}) do
          for _, pattern in ipairs({ "lib%s.a", "lib%s.so", "lib%s.dylib", "lib%s.so.*" }) do
            local found = util.trim(util.exec_capture("ls "
              .. quote(util.join(dir, pattern:format(link))) .. " 2>/dev/null | head -1") or "")
            if found ~= "" then libfiles[#libfiles + 1] = found; break end
          end
        end
      end
      fixed.libfiles = libfiles
      manifest = fixed
    end
    installed[pkg.name] = manifest
  end
  table.sort(resolved, function(a, b) return a.name < b.name end)
  M.write_lock(project, resolved)
  return resolved
end

--- Add package include/link settings.
local function resolve_relative(pkg, dir)
  if util.is_absolute(dir) then return dir end
  if not pkg.dir or pkg.dir == "" then return dir end
  -- Compile/link commands run with the project root as cwd, while pkg.dir is
  -- a path from the luamake process cwd: absolute avoids the mismatch.
  return util.absolute(util.join(pkg.dir, dir))
end

local function add_unique(list, value)
  for _, existing in ipairs(list) do
    if existing == value then return end
  end
  list[#list + 1] = value
end

local function apply_manifest(container, pkg, manifest)
  for _, dir in ipairs(manifest.includedirs or { "." }) do
    add_unique(container.includedirs, resolve_relative(pkg, dir))
  end
  for _, dir in ipairs(manifest.linkdirs or {}) do
    add_unique(container.linkdirs, resolve_relative(pkg, dir))
  end
  for _, link in ipairs(manifest.links or {}) do add_unique(container.links, link) end
  for _, define in ipairs(manifest.defines or {}) do add_unique(container.defines, define) end
  for _, flag in ipairs(manifest.cflags or {}) do add_unique(container.cflags, flag) end
  for _, flag in ipairs(manifest.cxxflags or {}) do add_unique(container.cxxflags or container.cflags, flag) end
  for _, flag in ipairs(manifest.ldflags or {}) do add_unique(container.ldflags or container.cflags, flag) end
end

--- Add package settings to project defaults (legacy behavior for
-- add_requires at project scope).
function M.apply(project, packages)
  for _, pkg in ipairs(packages or {}) do
    local manifest = M.manifest(project, pkg)
    apply_manifest(project, pkg, manifest)
  end
end

--- Apply target-scoped add_packages() settings, including package dependencies.
function M.apply_targets(project, packages)
  local by_name = {}
  for _, pkg in ipairs(packages or {}) do by_name[pkg.name] = pkg end
  local function apply_closure(target, pkg, seen)
    if seen[pkg.name] then return end
    seen[pkg.name] = true
    apply_manifest(target, pkg, M.manifest(project, pkg))
    for _, dep_name in ipairs(pkg.dep_names or {}) do
      local dep = by_name[dep_name]
      if dep then apply_closure(target, dep, seen) end
    end
  end
  for _, target in ipairs(project.targets or {}) do
    for _, req in ipairs(target.packages or {}) do
      local name = type(req) == "table" and req.name or M.parse_requirement(req)
      local pkg = by_name[name]
      if pkg then apply_closure(target, pkg, {}) end
    end
  end
end

--- Resolve + apply in one call (used by build/run/test).
function M.prepare(project, opts)
  local packages = M.resolve(project, opts)
  M.apply(project, packages)
  M.apply_targets(project, packages)
  return packages
end

-- ---------------------------------------------------------------------------
-- management commands
-- ---------------------------------------------------------------------------

function M.list_installed(project)
  local dir = M.cache_root(project) .. "/packages"
  local packages = {}
  for _, entry in ipairs(list_subdirs(dir)) do
    local meta = read_meta(util.join(dir, entry))
    packages[#packages + 1] = {
      dir = entry,
      name = meta and meta.name or entry,
      version = meta and meta.version or "?",
      sha256 = meta and meta.sha256 or "",
    }
  end
  return packages
end

function M.remove(project, name, version)
  local removed = 0
  for _, pkg in ipairs(M.list_installed(project)) do
    if pkg.name == name and (not version or pkg.version == version) then
      util.remove_all(util.join(M.cache_root(project) .. "/packages", pkg.dir), removal_root(project, util.join(M.cache_root(project) .. "/packages", pkg.dir)))
      removed = removed + 1
    end
  end
  return removed
end

return M
