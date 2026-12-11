-- luamake: package manager (pure Lua).
--
-- Repositories:
--   * local directory: packages/<name>/<version>/... (directory packages)
--     plus an optional index.lua with archive entries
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
  local chunk, err
  if setfenv then
    chunk, err = loadfile(path)
    if chunk then setfenv(chunk, env or {}) end
  else
    chunk, err = loadfile(path, "t", env or {})
  end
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
  local chunk
  if loadstring then
    chunk = loadstring(data, "@" .. tostring(cached))
  else
    chunk = load(data, "@" .. tostring(cached), "t", {})
  end
  if not chunk then return {} end
  local ok, result = pcall(chunk)
  if not ok or type(result) ~= "table" then return {} end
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
-- lockfile
-- ---------------------------------------------------------------------------

function M.lock_path(project)
  return project:path("luamake.lock")
end

function M.read_lock(project)
  local path = M.lock_path(project)
  local data = util.read_file(path)
  if not data then return nil end
  local chunk
  if loadstring then
    chunk = loadstring(data, "@luamake.lock")
  else
    chunk = load(data, "@luamake.lock", "t", {})
  end
  if not chunk then return nil end
  local ok, result = pcall(chunk)
  if not ok or type(result) ~= "table" then return nil end
  local map = {}
  for _, pkg in ipairs(result.packages or {}) do map[pkg.name] = pkg end
  return map
end

function M.write_lock(project, packages)
  local lines = { "return {", "  packages = {" }
  for _, pkg in ipairs(packages) do
    lines[#lines + 1] = string.format(
      "    { name = %q, version = %q, source = %q, sha256 = %q },",
      pkg.name, pkg.version, pkg.source or "", pkg.sha256 or "")
  end
  lines[#lines + 1] = "  },"
  lines[#lines + 1] = "}"
  util.write_file_atomic(M.lock_path(project), table.concat(lines, "\n") .. "\n")
end

-- ---------------------------------------------------------------------------
-- install
-- ---------------------------------------------------------------------------

function M.package_dir(project, pkg)
  return project:path(".luamake/packages/" .. pkg.name .. "-" .. pkg.version)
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
    "name=%s\nversion=%s\nsha256=%s\nsource=%s\n",
    pkg.name, pkg.version, hash or "", pkg.source or ""))
end

--- Download an archive into the project download cache.
function M.download(project, url, opts)
  local base = util.basename(url:gsub("%?.*$", ""))
  local dest = project:path(".luamake/downloads/" .. base)
  if util.exists(dest) then return dest end
  if opts.offline or not url:match("^https?://") then
    if not util.exists(dest) then
      error("package archive not cached and offline: " .. url, 0)
    end
    return dest
  end
  util.mkdir_p(util.dirname(dest))
  log.step("downloading " .. url)
  local ok = util.exec("curl -fsSL -o " .. quote(dest) .. " " .. quote(url))
  if not ok then
    os.remove(dest)
    error("download failed: " .. url, 0)
  end
  return dest
end

--- Extract a tar or tar.gz archive safely (rejects absolute paths, "..",
-- and symlinks that escape the destination).
function M.extract(archive, dest)
  local f = io.open(archive, "rb")
  if not f then error("cannot read archive " .. archive, 0) end
  local magic = f:read(2)
  f:close()
  local gzipped = magic == "\31\139"
  local tar_cmd = gzipped and "tar -tzf " or "tar -tf "
  local extract_cmd = gzipped and "tar -xzf " or "tar -xf "
  local listing = util.exec_capture(tar_cmd .. quote(archive) .. " 2>/dev/null")
  if not listing then error("cannot list archive " .. archive, 0) end
  for entry in listing:gmatch("[^\n]+") do
    local normalized = entry:gsub("^%./", "")
    if normalized:sub(1, 1) == "/" or normalized == ".."
       or normalized:find("^%.%./") or normalized:find("/%.%./") or normalized:find("/%.%.$") then
      error("unsafe archive entry '" .. entry .. "' in " .. archive, 0)
    end
  end
  util.mkdir_p(dest)
  if not util.exec(extract_cmd .. quote(archive) .. " -C " .. quote(dest) .. " --no-same-owner") then
    error("cannot extract " .. archive, 0)
  end
  -- reject symlinks escaping the destination
  local links = util.exec_capture("find " .. quote(dest) .. " -type l -print 2>/dev/null")
  for link in (links or ""):gmatch("[^\n]+") do
    local target = util.exec_capture("readlink -f " .. quote(link))
    target = util.trim(target or "")
    local abs_dest = util.trim(util.exec_capture("cd " .. quote(dest) .. " && pwd -P") or dest)
    if target == "" or target:sub(1, #abs_dest) ~= abs_dest then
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

local function install_dir_package(project, pkg, dest)
  util.remove_all(dest, project.rootdir)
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
  util.remove_all(tmp, project.rootdir)
  M.extract(archive, tmp)
  local root = find_manifest_root(tmp)
  util.remove_all(dest, project.rootdir)
  if root ~= tmp then
    util.mkdir_p(dest)
    if not util.exec("cp -R " .. quote(root) .. "/. " .. quote(dest) .. "/") then
      error("cannot install package " .. pkg.name, 0)
    end
    util.remove_all(tmp, project.rootdir)
  else
    os.rename(tmp, dest)
  end
  write_meta(dest, pkg, hash)
  pkg.dir = dest
end

--- Install one resolved package (cached by content hash).
function M.install(project, pkg, opts)
  opts = opts or {}
  local dest = M.package_dir(project, pkg)
  local meta = read_meta(dest)
  if meta and meta.version == pkg.version and (not pkg.sha256 or pkg.sha256 == "" or meta.sha256 == pkg.sha256) then
    pkg.dir = dest
    pkg.sha256 = meta.sha256
    return pkg
  end
  log.step("installing " .. pkg.name .. " " .. pkg.version)
  if pkg.kind == "dir" then
    install_dir_package(project, pkg, dest)
  else
    install_archive_package(project, pkg, dest, opts)
  end
  log.ok("installed " .. pkg.name .. " " .. pkg.version)
  return pkg
end

--- Read an installed package manifest.
function M.manifest(project, pkg)
  local dir = pkg.dir or M.package_dir(project, pkg)
  local path = util.join(dir, "luamake.pkg")
  if not util.exists(path) then
    return { name = pkg.name, version = pkg.version, includedirs = { "." } }
  end
  return load_lua_file(path, {}) or {}
end

-- ---------------------------------------------------------------------------
-- resolution
-- ---------------------------------------------------------------------------

local function parse_requirement(req)
  local name, constraint = tostring(req):match("^([%w_%-%.]+)%s*(.-)%s*$")
  if not name then return nil end
  return name, constraint ~= "" and constraint or "*"
end
M.parse_requirement = parse_requirement

local function candidate_available(project, cand, opts)
  local dest = M.package_dir(project, cand)
  local meta = read_meta(dest)
  if meta and meta.version == cand.version then return true end
  if cand.kind == "dir" and cand.path and util.exists(cand.path) then return true end
  if cand.kind == "archive" and not opts.offline then return true end
  return false
end

function M.find_candidate(project, name, constraints, lock, opts)
  if lock and lock[name] and candidate_available(project, lock[name], opts) then
    local version = lock[name].version
    local ok = true
    for _, constraint in ipairs(constraints) do
      if not semver.satisfies(version, constraint) then ok = false; break end
    end
    if ok then
      local locked = {}
      for k, v in pairs(lock[name]) do locked[k] = v end
      locked.kind = locked.kind or "cache"
      if not locked.kind or locked.kind == "cache" then
        -- reuse the installed/cached copy; its origin is the recorded source
        locked.kind = "dir"
        locked.path = M.package_dir(project, locked)
      end
      return locked
    end
  end

  local candidates = {}
  for _, repo in ipairs(project.repositories or {}) do
    local kind, path = repo_kind(repo.url)
    for _, cand in ipairs(repo_candidates(project, { url = repo.url, kind = kind, path = path }, name, opts)) do
      candidates[#candidates + 1] = cand
    end
  end
  local best
  for _, cand in ipairs(candidates) do
    local ok = true
    for _, constraint in ipairs(constraints) do
      if not semver.satisfies(cand.version, constraint) then ok = false; break end
    end
    if ok and (not best or semver.compare(cand.version, best.version) > 0) then best = cand end
  end
  return best
end

--- Resolve add_requires()/project.requires, install packages and write the
-- lockfile. Returns the list of installed packages.
function M.resolve(project, opts)
  opts = opts or {}
  if #(project.requires or {}) == 0 then return {} end
  local lock = M.read_lock(project)
  local resolved = {}
  local constraints = {}
  local queue = {}
  for _, req in ipairs(project.requires) do queue[#queue + 1] = req end

  while #queue > 0 do
    local req = table.remove(queue, 1)
    local name, constraint = parse_requirement(req)
    if not name then error("invalid requirement: " .. tostring(req), 0) end
    constraints[name] = constraints[name] or {}
    constraints[name][#constraints[name] + 1] = constraint

    local existing = resolved[name]
    if existing then
      for _, c in ipairs(constraints[name]) do
        if not semver.satisfies(existing.version, c) then
          error("version conflict for '" .. name .. "': " .. existing.version
            .. " does not satisfy " .. c, 0)
        end
      end
    else
      local cand = M.find_candidate(project, name, constraints[name], lock, opts)
      if not cand then
        error("cannot resolve package '" .. name .. "'"
          .. (#constraints[name] > 0 and (" (" .. table.concat(constraints[name], ", ") .. ")") or "")
          .. (opts.offline and " in offline mode" or ""), 0)
      end
      M.install(project, cand, opts)
      resolved[name] = cand
      local manifest = M.manifest(project, cand)
      for _, dep in ipairs(manifest.deps or {}) do queue[#queue + 1] = dep end
    end
  end

  local list = {}
  for _, pkg in pairs(resolved) do list[#list + 1] = pkg end
  table.sort(list, function(a, b) return a.name < b.name end)
  M.write_lock(project, list)
  return list
end

--- Add package include/link settings to the project defaults.
function M.apply(project, packages)
  local function add(field, value)
    local list = project[field]
    if not list then return end
    for _, existing in ipairs(list) do
      if existing == value then return end
    end
    list[#list + 1] = value
  end
  for _, pkg in ipairs(packages or {}) do
    local manifest = M.manifest(project, pkg)
    for _, dir in ipairs(manifest.includedirs or { "." }) do
      add("includedirs", util.join(pkg.dir, dir))
    end
    for _, dir in ipairs(manifest.linkdirs or {}) do
      add("linkdirs", util.join(pkg.dir, dir))
    end
    for _, link in ipairs(manifest.links or {}) do add("links", link) end
    for _, define in ipairs(manifest.defines or {}) do add("defines", define) end
    for _, flag in ipairs(manifest.cflags or {}) do add("cflags", flag) end
  end
end

--- Resolve + apply in one call (used by build/run/test).
function M.prepare(project, opts)
  local packages = M.resolve(project, opts)
  M.apply(project, packages)
  return packages
end

-- ---------------------------------------------------------------------------
-- management commands
-- ---------------------------------------------------------------------------

function M.list_installed(project)
  local dir = project:path(".luamake/packages")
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
      util.remove_all(util.join(project:path(".luamake/packages"), pkg.dir), project.rootdir)
      removed = removed + 1
    end
  end
  return removed
end

return M
