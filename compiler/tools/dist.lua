-- Builds an installable LuaNC distribution.
--
-- Layout of the tarball (extract directly into a prefix):
--
--   bin/luanc                    native CLI
--   share/luanc/runtime/         C runtime sources and headers
--   share/luanc/lib/src/         compiler library sources (rebuild/embed)
--   share/luanc/lib/tools/       CLI entry source
--   share/luanc/examples/        example programs
--   share/luanc/docs/            documentation
--   share/luanc/VERSION          version string
--   share/luanc/ABI              ABI, runtime signature and platform
--   share/luanc/MANIFEST         every installed file (for uninstall)
--   share/luanc/SHA256SUMS       checksums, paths relative to the prefix
--
-- usage: lua5.4 compiler/tools/dist.lua [--out DIR] [--stage DIR]
--        [--no-tar]
--
-- The native CLI is built by the compiler under test; nothing in the
-- installed tree refers back to this checkout.

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
if here:sub(1, 1) ~= "/" then
  local pwd = io.popen("pwd"):read("*l")
  here = (pwd or ".") .. "/" .. here
end
local compiler = here .. "/.."
local srcroot = compiler .. "/src"
package.path = srcroot .. "/?.lua;" .. srcroot .. "/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local signature = require("luanc.backend.c.signature")

local opts = {}
do
  local i = 1
  while i <= #arg do
    local a = arg[i]
    if a == "--out" then opts.out = arg[i + 1]; i = i + 2
    elseif a == "--stage" then opts.stage = arg[i + 1]; i = i + 2
    elseif a == "--no-tar" then opts.notar = true; i = i + 1
    elseif a == "-h" or a == "--help" then
      print("usage: lua5.4 compiler/tools/dist.lua [--out DIR] [--stage DIR] [--no-tar]")
      os.exit(0)
    else
      io.stderr:write("dist: unknown option " .. a .. "\n")
      os.exit(2)
    end
  end
end

local function shquote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function run(cmd, what)
  local ok, why, code = os.execute(cmd)
  if not (ok == true or ok == 0) then
    io.stderr:write(string.format("dist: %s failed (exit %s)\n", what or cmd, tostring(code or why)))
    os.exit(1)
  end
end

local function readfile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local d = f:read("*a")
  f:close()
  return d
end

local function writefile(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

local function mkdir(path)
  run("mkdir -p " .. shquote(path), "mkdir " .. path)
end

local base = os.getenv("TMPDIR") or "/tmp"
local stamp = string.format("%d-%d", os.time(), math.random(1, 1000000))
local stage = opts.stage or (base:gsub("/$", "") .. "/luanc-dist-" .. stamp)
local outdir = opts.out or stage
mkdir(stage)
mkdir(outdir)

-- Platform tag for the tarball name (informational; the binary is what it is).
local platform = "unknown"
do
  local p = io.popen("uname -s -m 2>/dev/null")
  if p then
    local line = p:read("*l")
    p:close()
    if line then platform = line:lower():gsub("%s+", "-") end
  end
end

local runtime = os.getenv("LUANC_RUNTIME_DIR")
if not runtime or runtime == "" then
  runtime = compiler .. "/src/luanc/backend/c/runtime"
end

local function read_module(name)
  local rel = name:gsub("%.", "/")
  for _, cand in ipairs({ srcroot .. "/" .. rel .. ".lua", srcroot .. "/" .. rel .. "/init.lua" }) do
    local src = readfile(cand)
    if src then return src, "@" .. cand end
  end
  return nil
end

local function copy_tree(from, to)
  mkdir(to)
  run(string.format("cp -a %s/. %s/", shquote(from), shquote(to)), "copy " .. from)
end

-- Every file below dir, relative, sorted.
local function files_under(dir)
  local p = io.popen("cd " .. shquote(dir) .. " && find . -type f | sort")
  local list = {}
  if p then
    for line in p:lines() do list[#list + 1] = line:gsub("^%./", "") end
    p:close()
  end
  return list
end

-- 1. Native CLI.
mkdir(stage .. "/bin")
io.write("dist: building the native CLI...\n")
do
  -- Dynamic mode: the CLI is then complete, including `build`, which
  -- evaluates the manifest project at run time (a strict CLI cannot: it
  -- has no `load` by contract, L-026).
  local result = driver.compile_project(assert(readfile(here .. "/luanc.lua")), "@" .. here .. "/luanc.lua", {
    emit = "exe", output = stage .. "/bin/luanc", optimize = 1, mode = "dynamic",
    read_module = read_module,
    backend = function(lowered, o) return backend.compile(lowered, o) end,
  })
  assert(result.stage == "exe", "no CLI executable")
end

-- 2. Runtime sources and headers (needed by later compilations).
copy_tree(runtime, stage .. "/share/luanc/runtime")

-- The launcher: the single-executable form of `luanc run` for build tools
-- that quote their interpreter as one command name (G6.1).
run("cp " .. shquote(here .. "/luanc-run") .. " " .. shquote(stage .. "/bin/luanc-run"))
run("chmod +x " .. shquote(stage .. "/bin/luanc-run"))

-- 3. Compiler library and CLI entry source (self-compilation, embedding).
copy_tree(srcroot, stage .. "/share/luanc/lib/src")
mkdir(stage .. "/share/luanc/lib/tools")
run("cp " .. shquote(here .. "/luanc.lua") .. " " .. shquote(stage .. "/share/luanc/lib/tools/luanc.lua"))

-- 4. Examples and documentation.
mkdir(stage .. "/share/luanc/examples")
run("cp " .. shquote(compiler .. "/examples/hello.lua") .. " " .. shquote(stage .. "/share/luanc/examples/hello.lua"))
mkdir(stage .. "/share/luanc/docs")
for _, doc in ipairs({ "README.md", "docs/INSTALL.md", "docs/contracts.md", "docs/limitations.md", "docs/decisions.md" }) do
  local src = compiler .. "/" .. doc
  if readfile(src) then
    run("cp " .. shquote(src) .. " " .. shquote(stage .. "/share/luanc/docs/" .. doc:gsub(".*/", "")))
  end
end

-- 5. Version, ABI and platform information.
writefile(stage .. "/share/luanc/VERSION", driver.VERSION .. "\n")
writefile(stage .. "/share/luanc/ABI", table.concat({
  "abi " .. require("luanc.backend.c.emit").DYNABI,
  "runtime-signature " .. signature.runtime(runtime, signature.SOURCES),
  "platform " .. platform,
  "compiler-version " .. driver.VERSION,
}, "\n") .. "\n")

-- 6. Manifest and checksums (paths relative to the prefix).
local files = files_under(stage)
local manifest, sums = {}, {}
for _, rel in ipairs(files) do
  if rel ~= "share/luanc/MANIFEST" and rel ~= "share/luanc/SHA256SUMS" then
    manifest[#manifest + 1] = rel
    local p = io.popen("sha256sum " .. shquote(stage .. "/" .. rel))
    local line = p and p:read("*l")
    if p then p:close() end
    assert(line, "cannot hash " .. rel)
    local hex = line:match("^(%x+)")
    sums[#sums + 1] = hex .. "  " .. rel
  end
end
writefile(stage .. "/share/luanc/MANIFEST", table.concat(manifest, "\n") .. "\n")
writefile(stage .. "/share/luanc/SHA256SUMS", table.concat(sums, "\n") .. "\n")

-- 7. Tarball (deterministic metadata: no timestamps, owner, ordering from
-- this machine, or umask-dependent file modes).
local tarball = string.format("%s/luanc-%s-%s.tar.gz", outdir:gsub("/$", ""), driver.VERSION, platform)
if not opts.notar then
  run(string.format(
    "tar -C %s --sort=name --mtime='@0' --owner=0 --group=0 --numeric-owner --mode='u=rwX,go=rX' -czf %s bin share",
    shquote(stage), shquote(tarball)), "tar")
  io.write("dist: wrote " .. tarball .. "\n")
end
io.write("dist: staged in " .. stage .. "\n")
