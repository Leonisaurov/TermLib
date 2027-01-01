-- Test the opt-in, manifest-pinned fastlib loader using a disposable package.
-- The package digest is embedded in each generated host; an adjacent manifest
-- alone is never accepted as the trust root.
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
if here:sub(1, 1) ~= "/" then
  local pwd = io.popen("pwd"):read("*l")
  here = (pwd or ".") .. "/" .. here
end
package.path = here .. "/?.lua;" .. here .. "/../src/?.lua;" ..
  here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local build_c = require("luanc.backend.c.build")
local signature = require("luanc.backend.c.signature")
local emit = require("luanc.backend.c.emit")
local T = require("support")
local ref = os.getenv("LUA") or "lua5.4"
local srcdir = here .. "/../src"
local runtime = srcdir .. "/luanc/backend/c/runtime"
local cli_source = here .. "/../tools/luanc.lua"
local base = os.getenv("TMPDIR") or "/tmp"
local work = string.format("%s/luanc-fastlib-package-%d-%d", base:gsub("/$", ""),
  os.time(), math.random(1, 1000000))
assert(T.run("mkdir -m 700 -p " .. T.shquote(work)), "cannot create test work directory")

local function sha_file(path)
  local p = assert(io.popen("sha256sum -- " .. T.shquote(path), "r"))
  local line = p:read("*l") or ""
  local ok, _, code = p:close()
  assert(ok and (code == nil or code == 0), "sha256sum failed for " .. path)
  return assert(line:match("^(%x+)"):lower())
end

local function read(path)
  local data = T.readfile(path)
  assert(data, "cannot read " .. path)
  return data
end
local function write(path, data) T.writefile(path, data) end

local function names(dir)
  local p = assert(io.popen("find " .. T.shquote(dir) ..
    " -mindepth 1 -maxdepth 1 -printf '%f\\n' | LC_ALL=C sort", "r"))
  local out = {}
  for line in p:lines() do out[#out + 1] = line end
  local ok, _, code = p:close()
  assert(ok and (code == nil or code == 0), "find failed for " .. dir)
  return out
end

local FNV_OFFSET, FNV_PRIME = 1469598103934665603, 1099511628211
local function hash_bytes(s, h)
  for i = 1, #s do h = (h ~ s:byte(i)) * FNV_PRIME end
  return h
end

local function tree_hash(root, h)
  for _, name in ipairs(names(root)) do
    local path = root .. "/" .. name
    if T.run("test -d " .. T.shquote(path)) then
      h = hash_bytes("d", h)
      h = hash_bytes(name .. "\0", h)
      h = tree_hash(path, h)
    elseif T.run("test -f " .. T.shquote(path)) then
      h = hash_bytes("f", h)
      h = hash_bytes(name .. "\0", h)
      h = hash_bytes(read(path), h)
    end
  end
  return h
end

local function tree_sha256(root, output)
  local f = assert(io.open(output, "wb"))
  local function append(dir)
    for _, name in ipairs(names(dir)) do
      local path = dir .. "/" .. name
      if T.run("test -d " .. T.shquote(path)) then
        f:write("d", name, "\0")
        append(path)
      elseif T.run("test -f " .. T.shquote(path)) then
        f:write("f", name, "\0", read(path))
      end
    end
  end
  append(root)
  f:close()
  return sha_file(output)
end

local function read_module(name)
  local rel = name:gsub("%.", "/")
  for _, path in ipairs({ srcdir .. "/" .. rel .. ".lua", srcdir .. "/" .. rel .. "/init.lua" }) do
    local source = T.readfile(path)
    if source then return source, "@" .. path end
  end
  return nil
end

local function compile(source, chunkname, output, mode, cflags)
  local result = driver.compile_project(source, chunkname, {
    emit = "exe", output = output, mode = mode or "dynamic", optimize = 1,
    experimental_ir_interpreter = mode == "dynamic", static_load = false,
    read_module = read_module,
    backend = function(lowered, opts)
      if cflags then opts.cflags = cflags end
      return backend.compile(lowered, opts)
    end,
  })
  assert(result.stage == "exe", "compiler did not produce an executable")
end

local native_cli = work .. "/luanc"
compile(read(cli_source), "@" .. cli_source, native_cli, "dynamic")
local cache_home = work .. "/cache-home"
assert(T.run("mkdir -m 700 -p " .. T.shquote(cache_home)))
local prebuild = string.format(
  "env XDG_CACHE_HOME=%s LUANC_BIN=%s LUANC_SRC=%s LUANC_RUNTIME_DIR=%s %s prebuild-fastlib",
  T.shquote(cache_home), T.shquote(native_cli), T.shquote(srcdir), T.shquote(runtime), T.shquote(native_cli))
local pc, po, pe = T.capture(T.timeout_prefix(300) .. prebuild,
  work .. "/prebuild.out", work .. "/prebuild.err", work .. "/prebuild.code")
assert(pc == "0", "prebuild failed: " .. tostring(pe) .. " " .. tostring(po))
local files_cmd = "find " .. T.shquote(cache_home .. "/luanc/fastlib") ..
  " -maxdepth 1 -type f -name 'fast-*.so' -print | LC_ALL=C sort"
local fp = assert(io.popen(files_cmd, "r"))
local source_fastlib = fp:read("*l")
local fok, _, fcode = fp:close()
assert(fok and (fcode == nil or fcode == 0) and source_fastlib, "prebuild produced no fastlib")
local package_dir = work .. "/package"
assert(T.run("mkdir -m 700 -p " .. T.shquote(package_dir)))
local artifact = package_dir .. "/" .. source_fastlib:match("([^/]+)$")
assert(T.run("cp " .. T.shquote(source_fastlib) .. " " .. T.shquote(artifact)))

local compiler_id = hash_bytes(native_cli, FNV_OFFSET)
compiler_id = hash_bytes(read(native_cli), compiler_id)
local source_id = tree_hash(srcdir, FNV_OFFSET)
local source_id_hex = string.format("%016x", source_id)
local compiler_id_hex = string.format("%016x", compiler_id)
local runtime_sig = signature.runtime(runtime, signature.SOURCES)
local abi = emit.DYNABI
local target = "x64"
local cc_detail = assert(build_c.compiler_identity("cc"), "C compiler identity unavailable")
write(work .. "/cc-identity.txt", cc_detail)
local cc_identity = "sha256:" .. sha_file(work .. "/cc-identity.txt")
local cflags = "-O2 -DLNC_DYNAMIC=1"
local source_sha = tree_sha256(srcdir, work .. "/source-tree.bin")
local frontend_sha = sha_file(srcdir .. "/luanc/backend/x64/fastlib.lua")
local manifest_path = package_dir .. "/fastlib.manifest"

local function manifest_text(overrides)
  overrides = overrides or {}
  local key = source_fastlib:match("fast%-([%da-f]+)%.so$")
  local fields = {
    { "format", "LUANC-FASTLIB-PACKAGE-1" },
    { "artifact", artifact:match("([^/]+)$") },
    { "artifact_sha256", sha_file(artifact) },
    { "cache_key", key },
    { "abi", abi }, { "runtime", runtime_sig }, { "target", target },
    { "source_sha256", source_sha }, { "source_id", source_id_hex },
    { "compiler_sha256", sha_file(native_cli) }, { "compiler_id", compiler_id_hex },
    { "cc_identity", cc_identity }, { "cflags", cflags },
    { "frontend_sha256", frontend_sha },
  }
  for _, pair in ipairs(fields) do if overrides[pair[1]] then pair[2] = overrides[pair[1]] end end
  local lines = {}
  for _, pair in ipairs(fields) do lines[#lines + 1] = pair[1] .. "=" .. pair[2] end
  return table.concat(lines, "\n") .. "\n"
end

local original_manifest = manifest_text()
write(manifest_path, original_manifest)
local manifest_sha = sha_file(manifest_path)
local host_source = [[
local fn, err = load("return 40 + 2", "=packaged-fastlib", "t")
if not fn then print("PACKAGE_REJECT", tostring(err)); return end
print("PACKAGE_OK", debug.getinfo(fn, "S").what, fn())
]]

local function build_pinned_host(path, pin)
  local flags = table.concat({
    "-DLNC_FASTLIB_PACKAGE_REQUIRED=1",
    "-DLNC_FASTLIB_PACKAGE_MANIFEST_SHA256='\"" .. pin .. "\"'",
    "-DLNC_FASTLIB_PACKAGE_CC_IDENTITY='\"" .. cc_identity .. "\"'",
    "-DLNC_FASTLIB_PACKAGE_CFLAGS='\"" .. cflags .. "\"'",
  }, " ")
  compile(host_source, "@fastlib-package-host", path, "dynamic", flags)
end

local host = work .. "/package-host"
build_pinned_host(host, manifest_sha)
local no_cc = work .. "/no-cc"
assert(T.run("mkdir -m 700 -p " .. T.shquote(no_cc)))
local marker = work .. "/cc-used"
write(no_cc .. "/cc", "#!/bin/sh\nprintf called >" .. T.shquote(marker) .. "\nexit 91\n")
assert(T.run("chmod 700 " .. T.shquote(no_cc .. "/cc")))
local path_env = no_cc .. ":/usr/bin:/bin"

local function run_host(exe, apath, mpath, stress)
  local env = string.format(
    "env PATH=%s LUANC_BIN=%s LUANC_SRC=%s LUANC_RUNTIME_DIR=%s LUANC_LOAD_POLICY=interpreter LUANC_FASTLIB_PACKAGE=%s LUANC_FASTLIB_MANIFEST=%s LUANC_JIT_DEBUG=1 %s %s",
    T.shquote(path_env), T.shquote(native_cli), T.shquote(srcdir), T.shquote(runtime),
    T.shquote(apath), T.shquote(mpath), stress and "LUANC_GCSTRESS=1" or "", T.shquote(exe))
  return T.capture(env, work .. "/run.out", work .. "/run.err", work .. "/run.code")
end

local function expect_reject(name, exe, apath, mpath)
  local code, out, err = run_host(exe, apath, mpath, false)
  if code == "0" and out and out:find("PACKAGE_REJECT", 1, true) and
      err and err:find("packaged fastlib manifest, digest or identity mismatch", 1, true) then
    io.write("ok   " .. name .. " rejected before fastlib dlopen\n")
    return true
  end
  io.write(string.format("FAIL %s exit=%s stdout=%q stderr=%q\n", name,
    T.exit_label(code), out or "", err or ""))
  return false
end

local passed, failed = 0, 0
local function check(name, cond)
  if cond then passed = passed + 1; io.write("ok   " .. name .. "\n")
  else failed = failed + 1; io.write("FAIL " .. name .. "\n") end
end

local code, out, err = run_host(host, artifact, manifest_path, false)
check("pinned artifact loads and executes source", code == "0" and out == "PACKAGE_OK\tC\t42\n")
code, out, err = run_host(host, artifact, manifest_path, true)
check("pinned artifact loads under forced GC", code == "0" and out == "PACKAGE_OK\tC\t42\n")
check("package execution invoked no C compiler", T.readfile(marker) == nil)

local corrupt_dir = work .. "/corrupt"
assert(T.run("mkdir -m 700 -p " .. T.shquote(corrupt_dir)))
local corrupt = corrupt_dir .. "/" .. artifact:match("([^/]+)$")
assert(T.run("cp " .. T.shquote(artifact) .. " " .. T.shquote(corrupt)))
do
  local f = assert(io.open(corrupt, "r+b")); assert(f:seek("set", 128)); f:write("X"); f:close()
end
check("corrupt artifact rejected", expect_reject("corrupt artifact", host, corrupt, manifest_path))

local tampered_manifest = work .. "/tampered.manifest"
write(tampered_manifest, original_manifest:gsub("target=x64", "target=arm64"))
check("tampered manifest rejected", expect_reject("tampered manifest", host, artifact, tampered_manifest))

local symlink = work .. "/artifact-link.so"
assert(T.run("ln -s " .. T.shquote(artifact) .. " " .. T.shquote(symlink)))
check("symlink artifact path rejected", expect_reject("symlink artifact", host, symlink, manifest_path))

local variants = {
  { "foreign ABI", { abi = "foreign-abi" } },
  { "foreign target", { target = "arm64" } },
  { "source identity mismatch", { source_id = "0000000000000000" } },
  { "compiler identity mismatch", { compiler_id = "0000000000000000" } },
  { "compiler digest mismatch", { compiler_sha256 = string.rep("0", 64) } },
  { "toolchain mismatch", { cc_identity = "sha256:" .. string.rep("0", 64) } },
  { "flags mismatch", { cflags = "-O0" } },
  { "frontend mismatch", { frontend_sha256 = string.rep("0", 64) } },
}
for i, variant in ipairs(variants) do
  local vpath = work .. "/variant-" .. i .. ".manifest"
  write(vpath, manifest_text(variant[2]))
  local vhost = work .. "/variant-" .. i
  build_pinned_host(vhost, sha_file(vpath))
  check(variant[1] .. " rejected", expect_reject(variant[1], vhost, artifact, vpath))
end

io.write(string.format("\n%d passed, %d failed\n", passed, failed))
if failed > 0 then os.exit(1) end
