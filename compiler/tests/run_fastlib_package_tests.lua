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
    " -mindepth 1 -maxdepth 1 -printf '%f\\0'", "r"))
  local raw = p:read("*a") or ""
  local out = {}
  local ok, _, code = p:close()
  assert(ok and (code == nil or code == 0), "find failed for " .. dir)
  assert(raw == "" or raw:sub(-1) == "\0", "unterminated source-tree entry")
  for name in raw:gmatch("([^\0]*)\0") do out[#out + 1] = name end
  table.sort(out)
  return out
end

local function tree_sha256(root, output)
  local f = assert(io.open(output, "wb"))
  local function append(dir, children)
    children = children or names(dir)
    for _, name in ipairs(children) do
      local path = dir .. "/" .. name
      assert(not T.run("test -L " .. T.shquote(path)), "source tree contains symlink: " .. path)
      if T.run("test -d " .. T.shquote(path)) then
        local descendants = names(path)
        f:write("D", string.pack(">I8", #name), name, string.pack(">I8", #descendants))
        append(path, descendants)
      elseif T.run("test -f " .. T.shquote(path)) then
        local data = read(path)
        f:write("F", string.pack(">I8", #name), name,
          string.pack(">I8", #data), data)
      else
        error("unsupported source-tree entry: " .. path)
      end
    end
  end
  f:write("LUANC-SOURCE-TREE-1\0")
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

local compiler_sha = sha_file(native_cli)
local compiler_id_hex = compiler_sha:sub(1, 16)
local runtime_sig = signature.runtime(runtime, signature.SOURCES)
local abi = emit.DYNABI
local machine_pipe = assert(io.popen("uname -m", "r"))
local machine = machine_pipe:read("*l") or ""
machine_pipe:close()
local target = ({ x86_64 = "x64", aarch64 = "arm64", arm64 = "arm64" })[machine]
assert(target, "unsupported test architecture: " .. machine)
local cc_name = os.getenv("CC") or "cc"
local cc_detail = assert(build_c.compiler_identity(cc_name), "C compiler identity unavailable")
write(work .. "/cc-identity.txt", cc_detail)
local cc_identity = "sha256:" .. sha_file(work .. "/cc-identity.txt")
local cflags = "-O2 -DLNC_DYNAMIC=1"
local source_sha = tree_sha256(srcdir, work .. "/source-tree.bin")
local source_id_hex = source_sha:sub(1, 16)
local frontend_sha = sha_file(srcdir .. "/luanc/backend/" .. target .. "/fastlib.lua")
local package_key = source_fastlib:match("fast%-([%da-f]+)%.so$")
local manifest_path = package_dir .. "/fastlib.manifest"

local function manifest_text(overrides)
  overrides = overrides or {}
  local fields = {
    { "format", "LUANC-FASTLIB-PACKAGE-1" },
    { "artifact", artifact:match("([^/]+)$") },
    { "artifact_sha256", sha_file(artifact) },
    { "cache_key", package_key },
    { "abi", abi }, { "runtime", runtime_sig }, { "target", target },
    { "source_sha256", source_sha }, { "source_id", source_id_hex },
    { "compiler_sha256", compiler_sha }, { "compiler_id", compiler_id_hex },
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
local fn, err = load("local t, sum = {}, 0; for i = 1, 100 do t[i] = i; sum = sum + t[i] end; return sum", "=packaged-fastlib", "t")
if not fn then print("PACKAGE_REJECT", tostring(err)); return end
print("PACKAGE_OK", debug.getinfo(fn, "S").what, fn())
]]

local function build_pinned_host(path, pin)
  local flags = table.concat({
    "-DLNC_FASTLIB_PACKAGE_REQUIRED=1",
    "-DLNC_FASTLIB_PACKAGE_MANIFEST_SHA256='\"" .. pin .. "\"'",
    "-DLNC_FASTLIB_PACKAGE_CC_IDENTITY='\"" .. cc_identity .. "\"'",
    "-DLNC_FASTLIB_PACKAGE_CFLAGS='\"" .. cflags .. "\"'",
    "-DLNC_FASTLIB_PACKAGE_CACHE_KEY='\"" .. package_key .. "\"'",
    "-DLNC_FASTLIB_PACKAGE_SOURCE_ID='\"" .. source_id_hex .. "\"'",
    "-DLNC_FASTLIB_PACKAGE_SOURCE_SHA256='\"" .. source_sha .. "\"'",
    "-DLNC_FASTLIB_PACKAGE_COMPILER_ID='\"" .. compiler_id_hex .. "\"'",
    "-DLNC_FASTLIB_PACKAGE_COMPILER_SHA256='\"" .. compiler_sha .. "\"'",
    "-DLNC_FASTLIB_PACKAGE_FRONTEND_SHA256='\"" .. frontend_sha .. "\"'",
  }, " ")
  compile(host_source, "@fastlib-package-host", path, "dynamic", flags)
end

local host = work .. "/package-host"
build_pinned_host(host, manifest_sha)
local no_cc = work .. "/no-cc"
assert(T.run("mkdir -m 700 -p " .. T.shquote(no_cc)))
local isolated_home = work .. "/isolated-home"
local no_source = work .. "/no-source"
assert(T.run("mkdir -m 700 -p " .. T.shquote(isolated_home) .. " " .. T.shquote(no_source)))
local marker = work .. "/cc-used"
for _, tool in ipairs({ "cc", "gcc", "clang", "luanc" }) do
  write(no_cc .. "/" .. tool, "#!/bin/sh\nprintf " .. tool .. " >>" .. T.shquote(marker) .. "\nexit 91\n")
  assert(T.run("chmod 700 " .. T.shquote(no_cc .. "/" .. tool)))
end
local path_env = no_cc .. ":/usr/bin:/bin"

local function run_host(exe, apath, mpath, stress)
  local env = string.format(
    "cd %s && env -i PATH=%s HOME=%s LUANC_LOAD_POLICY=interpreter LUANC_FASTLIB_PACKAGE=%s LUANC_FASTLIB_MANIFEST=%s LUANC_JIT_DEBUG=1 %s %s",
    T.shquote(no_source), T.shquote(path_env), T.shquote(isolated_home),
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

-- The production CLI calls this same Linux publisher only after completing
-- the package in a sibling staging directory.  Exercise its kernel-level
-- no-replace operation directly against existing empty/nonempty destinations,
-- symlinks, and competing publishers.
local publisher_source = here .. "/../tools/luanc_rename_noreplace.c"
local publisher = work .. "/rename-noreplace"
local publisher_compile = string.format("%s -O2 %s -o %s",
  T.shquote(cc_name), T.shquote(publisher_source), T.shquote(publisher))
local pccode, _, pcerr = T.capture(publisher_compile,
  work .. "/publisher-build.out", work .. "/publisher-build.err", work .. "/publisher-build.code")
assert(pccode == "0", "cannot build no-replace publisher: " .. tostring(pcerr))

local pub_good_src, pub_good_dst = work .. "/publish-good-src", work .. "/publish-good-dst"
assert(T.run("mkdir -m 700 " .. T.shquote(pub_good_src)))
write(pub_good_src .. "/winner", "good\n")
local good_code = T.capture(T.shquote(publisher) .. " " .. T.shquote(pub_good_src) .. " " .. T.shquote(pub_good_dst),
  work .. "/publish-good.out", work .. "/publish-good.err", work .. "/publish-good.code")
check("atomic publisher moves a completed package", good_code == "0" and
  T.readfile(pub_good_dst .. "/winner") == "good\n" and not T.run("test -e " .. T.shquote(pub_good_src)))

local pub_empty_src, pub_empty_dst = work .. "/publish-empty-src", work .. "/publish-empty-dst"
assert(T.run("mkdir -m 700 " .. T.shquote(pub_empty_src) .. " " .. T.shquote(pub_empty_dst)))
write(pub_empty_src .. "/winner", "source\n")
local empty_code = T.capture(T.shquote(publisher) .. " " .. T.shquote(pub_empty_src) .. " " .. T.shquote(pub_empty_dst),
  work .. "/publish-empty.out", work .. "/publish-empty.err", work .. "/publish-empty.code")
check("atomic publisher refuses an existing empty directory", empty_code ~= "0" and
  T.readfile(pub_empty_src .. "/winner") == "source\n" and not T.run("test -e " .. T.shquote(pub_empty_dst .. "/winner")))

local pub_link_src, pub_link_target, pub_link = work .. "/publish-link-src", work .. "/publish-link-target", work .. "/publish-link"
assert(T.run("mkdir -m 700 " .. T.shquote(pub_link_src) .. " " .. T.shquote(pub_link_target)))
assert(T.run("ln -s " .. T.shquote(pub_link_target) .. " " .. T.shquote(pub_link)))
write(pub_link_src .. "/winner", "source\n")
local link_code = T.capture(T.shquote(publisher) .. " " .. T.shquote(pub_link_src) .. " " .. T.shquote(pub_link),
  work .. "/publish-link.out", work .. "/publish-link.err", work .. "/publish-link.code")
check("atomic publisher refuses an existing symlink", link_code ~= "0" and
  T.readfile(pub_link_src .. "/winner") == "source\n" and T.run("test -L " .. T.shquote(pub_link)))

local pub_race_dst = work .. "/publish-race-dst"
local pub_race_a, pub_race_b = work .. "/publish-race-a", work .. "/publish-race-b"
assert(T.run("mkdir -m 700 " .. T.shquote(pub_race_a) .. " " .. T.shquote(pub_race_b)))
write(pub_race_a .. "/winner", "a\n"); write(pub_race_b .. "/winner", "b\n")
local race_cmd_a = "(" .. T.shquote(publisher) .. " " .. T.shquote(pub_race_a) .. " " ..
  T.shquote(pub_race_dst) .. " >/dev/null 2>&1; echo $? > " .. T.shquote(work .. "/race-a.code") .. ") &"
local race_cmd_b = "(" .. T.shquote(publisher) .. " " .. T.shquote(pub_race_b) .. " " ..
  T.shquote(pub_race_dst) .. " >/dev/null 2>&1; echo $? > " .. T.shquote(work .. "/race-b.code") .. ") &"
assert(T.run(race_cmd_a .. " " .. race_cmd_b .. " wait"))
local race_a = (T.readfile(work .. "/race-a.code") or ""):gsub("%s+$", "")
local race_b = (T.readfile(work .. "/race-b.code") or ""):gsub("%s+$", "")
check("concurrent atomic publishers elect one winner without replacement",
  ((race_a == "0" and race_b ~= "0") or (race_b == "0" and race_a ~= "0")) and
  (T.readfile(pub_race_dst .. "/winner") == "a\n" or T.readfile(pub_race_dst .. "/winner") == "b\n") and
  (T.run("test -d " .. T.shquote(pub_race_a)) ~= T.run("test -d " .. T.shquote(pub_race_b))))

local code, out, err = run_host(host, artifact, manifest_path, false)
check("pinned artifact loads and executes source", code == "0" and out == "PACKAGE_OK\tC\t5050\n")
code, out, err = run_host(host, artifact, manifest_path, true)
check("pinned artifact loads under forced GC", code == "0" and out == "PACKAGE_OK\tC\t5050\n")
check("package execution needed no LuaNC or C compiler", T.readfile(marker) == nil)

local corrupt_dir = work .. "/corrupt"
assert(T.run("mkdir -m 700 -p " .. T.shquote(corrupt_dir)))
local corrupt = corrupt_dir .. "/" .. artifact:match("([^/]+)$")
assert(T.run("cp " .. T.shquote(artifact) .. " " .. T.shquote(corrupt)))
do
  local f = assert(io.open(corrupt, "r+b")); assert(f:seek("set", 128)); f:write("X"); f:close()
end
check("corrupt artifact rejected", expect_reject("corrupt artifact", host, corrupt, manifest_path))

local tampered_manifest = work .. "/tampered.manifest"
local tampered_text, target_replacements = original_manifest:gsub("target=[^\n]+", "target=invalid", 1)
assert(target_replacements == 1, "expected exactly one target field to tamper")
write(tampered_manifest, tampered_text)
check("tampered manifest rejected", expect_reject("tampered manifest", host, artifact, tampered_manifest))

local symlink = work .. "/artifact-link.so"
assert(T.run("ln -s " .. T.shquote(artifact) .. " " .. T.shquote(symlink)))
check("symlink artifact path rejected", expect_reject("symlink artifact", host, symlink, manifest_path))
local manifest_symlink = work .. "/manifest-link"
assert(T.run("ln -s " .. T.shquote(manifest_path) .. " " .. T.shquote(manifest_symlink)))
check("symlink manifest path rejected", expect_reject("symlink manifest", host, artifact, manifest_symlink))

local function malformed_manifest_case(name, bytes)
  local path = work .. "/malformed-" .. name:gsub("[^%w]", "-") .. ".manifest"
  local exe = work .. "/malformed-" .. name:gsub("[^%w]", "-")
  write(path, bytes)
  build_pinned_host(exe, sha_file(path))
  check(name .. " manifest rejected", expect_reject(name, exe, artifact, path))
end
malformed_manifest_case("duplicate field", original_manifest .. "abi=luanc-dynamic-7\n")
malformed_manifest_case("unknown field", original_manifest .. "extra=ignored\n")
malformed_manifest_case("embedded NUL", original_manifest:gsub("format=", "format=\0", 1))
malformed_manifest_case("oversized", original_manifest .. string.rep("x", 17000))

local variants = {
  { "foreign ABI", { abi = "foreign-abi" } },
  { "foreign target", { target = target == "x64" and "arm64" or "x64" } },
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

-- A benign replacement DSO has a constructor marker.  The test interposer
-- swaps the mutable package pathname exactly when the runtime reaches dlopen.
-- A correct loader has already copied and sealed the verified bytes, so the
-- replacement constructor must never run.
local race_root = work .. "/race"
local race_package = race_root .. "/package"
local race_backup = race_root .. "/package-old"
local race_manifest = race_package .. "/fastlib.manifest"
local race_artifact = race_package .. "/race-fastlib.so"
local replacement = race_root .. "/replacement.so"
local constructor_marker = race_root .. "/replacement-constructor-ran"
local safe_source = string.format([[
const char *lnc_dynabi(void) { return "%s"; }
const char *lnc_dynruntime(void) { return "%s"; }
]], abi, runtime_sig)
local replacement_source = string.format([[
#include <fcntl.h>
#include <unistd.h>
const char *lnc_dynabi(void) { return "%s"; }
const char *lnc_dynruntime(void) { return "%s"; }
__attribute__((constructor)) static void mark_replacement(void) {
  int fd = open("%s", O_WRONLY | O_CREAT | O_TRUNC, 0600);
  static const char marker[] = "untrusted constructor ran\n";
  if (fd >= 0) { (void)write(fd, marker, sizeof marker - 1); close(fd); }
}
]], abi, runtime_sig, constructor_marker)
local race_preload_source = [[
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
static void *(*next_dlopen)(const char *, int);
static int (*next_open)(const char *, int, ...);
static int (*next_close)(int);
static int changed;
static int watched_manifest_fd = -1;
static int manifest_mutated;
int open(const char *path, int flags, ...) {
  mode_t create_mode = 0;
  int fd;
  const char *manifest = getenv("LUANC_RACE_MANIFEST");
  if (!next_open) next_open = (int (*)(const char *, int, ...))dlsym(RTLD_NEXT, "open");
  if (!next_open) return -1;
  if (flags & O_CREAT) {
    va_list ap; va_start(ap, flags); create_mode = (mode_t)va_arg(ap, int); va_end(ap);
    fd = next_open(path, flags, create_mode);
  } else fd = next_open(path, flags);
  if (fd >= 0 && manifest && strcmp(path, manifest) == 0) watched_manifest_fd = fd;
  return fd;
}
static int copy_file(const char *src, const char *dst) {
  int in = open(src, O_RDONLY), out;
  char buf[32768]; ssize_t n; size_t off;
  if (in < 0) return 0;
  out = open(dst, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (out < 0) { close(in); return 0; }
  while ((n = read(in, buf, sizeof buf)) > 0) {
    off = 0;
    while (off < (size_t)n) {
      ssize_t w = write(out, buf + off, (size_t)n - off);
      if (w <= 0) { close(in); close(out); return 0; }
      off += (size_t)w;
    }
  }
  close(in); close(out); return n == 0;
}
static void note_mutation(void) {
  const char *path = getenv("LUANC_RACE_HOOK_MARKER");
  static const char marker[] = "replacement installed before dlopen\n";
  int fd = path ? open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600) : -1;
  if (fd >= 0) { (void)write(fd, marker, sizeof marker - 1); close(fd); }
}
int close(int fd) {
  int rc;
  if (!next_close) next_close = (int (*)(int))dlsym(RTLD_NEXT, "close");
  if (!next_close) return -1;
  rc = next_close(fd);
  if (rc == 0 && fd == watched_manifest_fd && !manifest_mutated) {
    const char *mode = getenv("LUANC_RACE_MODE");
    const char *path = getenv("LUANC_FASTLIB_MANIFEST");
    const char *replacement = getenv("LUANC_RACE_REPLACEMENT_MANIFEST");
    watched_manifest_fd = -1;
    manifest_mutated = 1;
    if (mode && strcmp(mode, "manifest") == 0 && path && replacement &&
        copy_file(replacement, path) &&
        copy_file(getenv("LUANC_RACE_REPLACEMENT"), getenv("LUANC_RACE_PACKAGE")))
      note_mutation();
  }
  return rc;
}
static void replace_path(void) {
  const char *mode = getenv("LUANC_RACE_MODE");
  const char *path = getenv("LUANC_RACE_PACKAGE");
  const char *replacement = getenv("LUANC_RACE_REPLACEMENT");
  const char *dir = getenv("LUANC_RACE_DIR");
  const char *backup = getenv("LUANC_RACE_BACKUP");
  if (!mode || !path || !replacement) return;
  if (strcmp(mode, "in-place") == 0) {
    if (copy_file(replacement, path)) note_mutation();
    return;
  }
  if (strcmp(mode, "parent") == 0 && dir && backup) {
    const char *base = strrchr(path, '/');
    char dst[4096];
    if (!base || rename(dir, backup) != 0 || mkdir(dir, 0700) != 0) return;
    if (snprintf(dst, sizeof dst, "%s/%s", dir, base + 1) >= (int)sizeof dst) return;
    if (copy_file(replacement, dst)) note_mutation();
  }
}
void *dlopen(const char *path, int mode) {
  if (!next_dlopen) next_dlopen = (void *(*)(const char *, int))dlsym(RTLD_NEXT, "dlopen");
  if (!changed) { changed = 1; replace_path(); }
  return next_dlopen ? next_dlopen(path, mode) : NULL;
}
]]
local function make_race_fixture(name, mode)
  local root = race_root .. "/" .. name
  local dir = root .. "/package"
  local backup = root .. "/package-old"
  local path = dir .. "/race-fastlib.so"
  local mpath = dir .. "/fastlib.manifest"
  local exe = root .. "/package-host"
  local marker_path = root .. "/constructor-ran"
  local hook_marker = root .. "/dlopen-path-replaced"
  local replacement_manifest = root .. "/replacement.manifest"
  assert(T.run("mkdir -m 700 -p " .. T.shquote(dir)))
  write(root .. "/safe.c", safe_source)
  write(root .. "/replacement.c", replacement_source:gsub(constructor_marker, marker_path))
  assert(T.run(T.shquote(cc_name) .. " -shared -fPIC -o " .. T.shquote(path) .. " " .. T.shquote(root .. "/safe.c")))
  assert(T.run(T.shquote(cc_name) .. " -shared -fPIC -o " .. T.shquote(replacement) .. " " .. T.shquote(root .. "/replacement.c")))
  local race_text = manifest_text({ artifact = "race-fastlib.so", artifact_sha256 = sha_file(path) })
  write(mpath, race_text)
  if mode == "manifest" then
    write(replacement_manifest,
      manifest_text({ artifact = "race-fastlib.so", artifact_sha256 = sha_file(replacement) }))
  end
  build_pinned_host(exe, sha_file(mpath))
  local preload = root .. "/race-preload.so"
  write(root .. "/race-preload.c", race_preload_source)
  assert(T.run(T.shquote(cc_name) .. " -shared -fPIC -o " .. T.shquote(preload) .. " " .. T.shquote(root .. "/race-preload.c") .. " -ldl"))
  local command = string.format(
    "cd %s && env -i PATH=%s HOME=%s LD_PRELOAD=%s LUANC_RACE_MODE=%s LUANC_RACE_PACKAGE=%s LUANC_RACE_REPLACEMENT=%s LUANC_RACE_DIR=%s LUANC_RACE_BACKUP=%s LUANC_RACE_HOOK_MARKER=%s LUANC_RACE_MANIFEST=%s LUANC_RACE_REPLACEMENT_MANIFEST=%s LUANC_LOAD_POLICY=interpreter LUANC_FASTLIB_PACKAGE=%s LUANC_FASTLIB_MANIFEST=%s LUANC_JIT_DEBUG=1 %s",
    T.shquote(no_source), T.shquote(path_env), T.shquote(isolated_home), T.shquote(preload),
    T.shquote(mode), T.shquote(path), T.shquote(replacement), T.shquote(dir), T.shquote(backup), T.shquote(hook_marker),
    T.shquote(mpath), T.shquote(replacement_manifest),
    T.shquote(path), T.shquote(mpath), T.shquote(exe))
  local rc, stdout, stderr = T.capture(command, work .. "/race-" .. name .. ".out",
    work .. "/race-" .. name .. ".err", work .. "/race-" .. name .. ".code")
  local rejected = rc == "0" and stdout and stdout:find("PACKAGE_REJECT", 1, true) ~= nil
  local untouched = T.readfile(marker_path) == nil
  local replaced = T.readfile(hook_marker) ~= nil
  local label = mode == "manifest" and "manifest replacement after open" or "path replacement before dlopen"
  check(name .. " " .. label .. " did not run replacement constructor",
    rejected and untouched and replaced)
  return root
end
make_race_fixture("parent-replacement", "parent")
make_race_fixture("in-place-replacement", "in-place")
make_race_fixture("manifest-replacement", "manifest")

-- Exercise the real user CLI, not only the fixture's build-time helpers.  A
-- packaged application is moved and launched from a clean cwd/HOME with no
-- source/compiler/runtime variables; the wrapper chooses interpreter policy
-- and supplies only its adjacent pinned package paths.
local cli_package_src = work .. "/cli-package-app.lua"
local cli_package = work .. "/cli-package"
local cli_relocated = work .. "/relocated-cli-package"
local cli_tampered = work .. "/tampered-cli-package"
local cli_cwd = work .. "/cli-clean-cwd"
local path_cli_dir = work .. "/path-cli-bin"
write(cli_package_src, [[
local fn, err = load("local sum = 0; for i = 1, 100 do sum = sum + i end; return sum", "=cli-package", "t")
assert(fn, err)
local info = debug.getinfo(fn, "S")
assert(info and info.what == "C", "loaded chunk did not use the compiled-in interpreter closure")
print("CLI_PACKAGE_OK", info.what, fn())
]])
assert(T.run("mkdir -m 700 -p " .. T.shquote(path_cli_dir)))
assert(T.run("ln -s " .. T.shquote(native_cli) .. " " .. T.shquote(path_cli_dir .. "/luanc")))
local package_cmd = string.format("PATH=%s:$PATH CC=%s LUANC_RUNTIME_DIR=%s luanc package-fastlib %s -o %s",
  T.shquote(path_cli_dir), T.shquote(cc_name), T.shquote(runtime),
  T.shquote(cli_package_src), T.shquote(cli_package))
local pcode, pout, perr = T.capture(package_cmd, work .. "/cli-package.out",
  work .. "/cli-package.err", work .. "/cli-package.code")
check("CLI builds package with generated identity pins",
  pcode == "0" and pout and pout:find("created Native Dynamic fastlib package", 1, true) ~= nil)
local cli_dependencies = T.readfile(cli_package .. "/DEPENDENCIES.txt") or ""
check("package records actual direct ELF dependencies",
  cli_dependencies:find("ELF DT_NEEDED entries", 1, true) ~= nil and
  cli_dependencies:find("app: ", 1, true) ~= nil and
  cli_dependencies:find("fastlib.so: ", 1, true) ~= nil and
  cli_dependencies:find("/proc/self/fd", 1, true) ~= nil)
local package_manifest = T.readfile(cli_package .. "/fastlib.manifest") or ""
check("PATH symlink resolves to the running native CLI identity",
  package_manifest:find("compiler_sha256=" .. sha_file(native_cli), 1, true) ~= nil)
local manifest_before_reject = T.readfile(cli_package .. "/fastlib.manifest")
local no_overwrite_code, no_overwrite_out, no_overwrite_err = T.capture(package_cmd,
  work .. "/cli-package-refused.out", work .. "/cli-package-refused.err", work .. "/cli-package-refused.code")
check("CLI refuses an existing package without changing it",
  no_overwrite_code ~= "0" and manifest_before_reject ~= nil and
  T.readfile(cli_package .. "/fastlib.manifest") == manifest_before_reject and
  no_overwrite_err and no_overwrite_err:find("already exists", 1, true) ~= nil)
local broken_output_target = work .. "/broken-output-target"
local broken_output_link = work .. "/broken-output-link"
assert(T.run("ln -s " .. T.shquote(broken_output_target) .. " " .. T.shquote(broken_output_link)))
local broken_link_cmd = string.format("PATH=%s:$PATH CC=%s LUANC_RUNTIME_DIR=%s luanc package-fastlib %s -o %s",
  T.shquote(path_cli_dir), T.shquote(cc_name), T.shquote(runtime),
  T.shquote(cli_package_src), T.shquote(broken_output_link))
local broken_link_code, _, broken_link_err = T.capture(broken_link_cmd,
  work .. "/broken-link.out", work .. "/broken-link.err", work .. "/broken-link.code")
check("CLI refuses a dangling output symlink without creating its target",
  broken_link_code ~= "0" and broken_link_err and broken_link_err:find("must not be a symlink", 1, true) ~= nil and
  T.run("test -L " .. T.shquote(broken_output_link)) and not T.run("test -e " .. T.shquote(broken_output_target)))
local race_package = work .. "/concurrent-cli-package"
local function package_race_command(tag)
  return string.format("PATH=%s:$PATH CC=%s LUANC_RUNTIME_DIR=%s luanc package-fastlib %s -o %s > %s 2> %s; echo $? > %s",
    T.shquote(path_cli_dir), T.shquote(cc_name), T.shquote(runtime), T.shquote(cli_package_src),
    T.shquote(race_package), T.shquote(work .. "/package-race-" .. tag .. ".out"),
    T.shquote(work .. "/package-race-" .. tag .. ".err"),
    T.shquote(work .. "/package-race-" .. tag .. ".code"))
end
assert(T.run("(" .. package_race_command("a") .. ") & (" .. package_race_command("b") .. ") & wait || true"))
local race_package_a = (T.readfile(work .. "/package-race-a.code") or ""):gsub("%s+$", "")
local race_package_b = (T.readfile(work .. "/package-race-b.code") or ""):gsub("%s+$", "")
local race_package_winner = race_package_a == "0" and race_package_b ~= "0" or
  race_package_b == "0" and race_package_a ~= "0"
local race_package_leftovers = T.run("find " .. T.shquote(work) ..
  " -maxdepth 1 -type d -name 'concurrent-cli-package.tmp-*' -print -quit | grep -q .")
local race_run_code, race_run_out = T.capture("env -i PATH=/usr/bin:/bin HOME=" .. T.shquote(isolated_home) ..
  " LUANC_FASTLIB_PACKAGE=" .. T.shquote(race_package .. "/fastlib.so") ..
  " LUANC_FASTLIB_MANIFEST=" .. T.shquote(race_package .. "/fastlib.manifest") ..
  " LUANC_LOAD_POLICY=interpreter " .. T.shquote(race_package .. "/app"),
  work .. "/package-race-run.out", work .. "/package-race-run.err", work .. "/package-race-run.code")
check("concurrent package commands publish one complete package without replacement",
  race_package_winner and not race_package_leftovers and race_run_code == "0" and
  race_run_out == "CLI_PACKAGE_OK\tC\t5050\n")
assert(T.run("mkdir -m 700 -p " .. T.shquote(cli_cwd)))
assert(T.run("mv -- " .. T.shquote(cli_package) .. " " .. T.shquote(cli_relocated)))
local clean_cli_run = string.format("cd %s && env -i PATH=%s HOME=%s %s",
  T.shquote(cli_cwd), T.shquote(path_env), T.shquote(isolated_home), T.shquote(cli_relocated .. "/run"))
local rcode, rout = T.capture(clean_cli_run, work .. "/cli-run.out", work .. "/cli-run.err", work .. "/cli-run.code")
check("relocated CLI package runs without source or compiler",
  rcode == "0" and rout == "CLI_PACKAGE_OK\tC\t5050\n" and T.readfile(marker) == nil)
local unrelated_bin = work .. "/unrelated-bin"
assert(T.run("mkdir -m 700 -p " .. T.shquote(unrelated_bin)))
assert(T.run("ln -s " .. T.shquote(cli_relocated .. "/run") .. " " .. T.shquote(unrelated_bin .. "/luanc-run")))
local symlink_run = string.format("cd %s && env -i PATH=%s HOME=%s %s",
  T.shquote(cli_cwd), T.shquote(path_env), T.shquote(isolated_home), T.shquote(unrelated_bin .. "/luanc-run"))
local linkcode, linkout = T.capture(symlink_run,
  work .. "/symlink-run.out", work .. "/symlink-run.err", work .. "/symlink-run.code")
check("package runner resolves a symlink from an unrelated bin directory",
  linkcode == "0" and linkout == "CLI_PACKAGE_OK\tC\t5050\n" and T.readfile(marker) == nil)
local profile_path = work .. "/package-profile.log"
local profile_run = string.format(
  "cd %s && env -i PATH=%s HOME=%s LUANC_DYNPROFILE=%s %s",
  T.shquote(cli_cwd), T.shquote(path_env), T.shquote(isolated_home),
  T.shquote(profile_path), T.shquote(cli_relocated .. "/run"))
local prcode, prout = T.capture(profile_run, work .. "/package-profile.out",
  work .. "/package-profile.err", work .. "/package-profile.code")
local profile_data = T.readfile(profile_path) or ""
check("package profile separates manifest, snapshot, dlopen and interpreter phases",
  prcode == "0" and prout == "CLI_PACKAGE_OK\tC\t5050\n" and
  profile_data:find("phase=package_manifest", 1, true) ~= nil and
  profile_data:find("phase=package_snapshot", 1, true) ~= nil and
  profile_data:find("phase=package_dlopen", 1, true) ~= nil and
  profile_data:find("phase=load_ir", 1, true) ~= nil and
  profile_data:find("phase=ir_exec", 1, true) ~= nil)
local stress_cli_run = string.format("cd %s && env -i PATH=%s HOME=%s LUANC_GCSTRESS=1 %s",
  T.shquote(cli_cwd), T.shquote(path_env), T.shquote(isolated_home), T.shquote(cli_relocated .. "/run"))
local sgcode, sgout = T.capture(stress_cli_run, work .. "/cli-gc.out", work .. "/cli-gc.err", work .. "/cli-gc.code")
check("relocated CLI package survives forced GC",
  sgcode == "0" and sgout == "CLI_PACKAGE_OK\tC\t5050\n" and T.readfile(marker) == nil)
assert(T.run("cp -a " .. T.shquote(cli_relocated) .. " " .. T.shquote(cli_tampered)))
assert(T.run("printf x >> " .. T.shquote(cli_tampered .. "/fastlib.manifest")))
local tcode, tout = T.capture(string.format("cd %s && env -i PATH=%s HOME=%s %s",
  T.shquote(cli_cwd), T.shquote(path_env), T.shquote(isolated_home), T.shquote(cli_tampered .. "/run")),
  work .. "/cli-tampered.out", work .. "/cli-tampered.err", work .. "/cli-tampered.code")
check("CLI package rejects a replaced manifest",
  tcode ~= "0" and (not tout or not tout:find("CLI_PACKAGE_OK", 1, true)) and T.readfile(marker) == nil)

-- Real application case: package LuaMake from this checkout, then use the
-- packaged process to build Studio.  The package and working directory are
-- deliberately separate: the app needs the project's xmake.lua and sources,
-- while the packaged runtime must not need LuaNC, C compiler, or Lua in PATH.
local root_pipe = assert(io.popen("realpath -e -- " .. T.shquote(here .. "/../.."), "r"))
local repo_root = root_pipe:read("*l")
local rok, _, rcode = root_pipe:close()
assert(rok and (rcode == nil or rcode == 0) and repo_root, "cannot resolve TermLib root")
local luamake_package = work .. "/luamake-package"
local luamake_package_cmd = string.format("CC=%s LUANC_RUNTIME_DIR=%s %s package-fastlib %s --root %s -o %s",
  T.shquote(cc_name), T.shquote(runtime), T.shquote(native_cli),
  T.shquote(repo_root .. "/bin/luamake"), T.shquote(repo_root), T.shquote(luamake_package))
local lmcode, lmout = T.capture(luamake_package_cmd,
  work .. "/luamake-package.out", work .. "/luamake-package.err", work .. "/luamake-package.code")
check("CLI packages the real LuaMake application", lmcode == "0" and lmout and
  lmout:find("created Native Dynamic fastlib package", 1, true) ~= nil)
local no_runtime_tools = work .. "/no-runtime-tools"
assert(T.run("mkdir -m 700 -p " .. T.shquote(no_runtime_tools)))
local runtime_marker = work .. "/runtime-tool-used"
for _, tool in ipairs({ "lua", "lua5.1", "lua5.2", "lua5.3", "lua5.4", "lua5.5", "luajit", "luanc", "cc", "gcc", "clang" }) do
  write(no_runtime_tools .. "/" .. tool, "#!/bin/sh\nprintf " .. tool .. " >>" .. T.shquote(runtime_marker) .. "\nexit 91\n")
  assert(T.run("chmod 700 " .. T.shquote(no_runtime_tools .. "/" .. tool)))
end
local studio_build = string.format("cd %s && %s env -i PATH=%s HOME=%s LUANC_JIT_DEBUG=1 %s -F build studio",
  T.shquote(repo_root), T.timeout_prefix(120), T.shquote(no_runtime_tools .. ":/usr/bin:/bin"), T.shquote(isolated_home),
  T.shquote(luamake_package .. "/run"))
local sbcode, sbout, sberr = T.capture(studio_build,
  work .. "/package-studio.out", work .. "/package-studio.err", work .. "/package-studio.code")
local packaged_studio_sha = sbcode == "0" and T.readfile(repo_root .. "/build/bin/studio") and
  sha_file(repo_root .. "/build/bin/studio") or nil
local uses_packaged_frontend = sberr and sberr:find("experimental load%-ir status=1") ~= nil
check("packaged LuaMake builds Studio through the pinned interpreter frontend",
  sbcode == "0" and sbout and sbout:find("built studio", 1, true) ~= nil and
  uses_packaged_frontend and T.readfile(runtime_marker) == nil and packaged_studio_sha ~= nil)
local reference_studio = T.shquote(ref) .. " " .. T.shquote(repo_root .. "/bin/luamake") .. " -F build studio"
local rbcode, rbout = T.capture("cd " .. T.shquote(repo_root) .. " && " .. T.timeout_prefix(120) .. reference_studio,
  work .. "/reference-studio.out", work .. "/reference-studio.err", work .. "/reference-studio.code")
local reference_studio_sha = rbcode == "0" and T.readfile(repo_root .. "/build/bin/studio") and
  sha_file(repo_root .. "/build/bin/studio") or nil
check("packaged and PUC Lua Studio outputs match",
  sbcode == "0" and rbcode == "0" and sbout == rbout and packaged_studio_sha ~= nil and
  packaged_studio_sha == reference_studio_sha)

io.write(string.format("\n%d passed, %d failed\n", passed, failed))
if failed > 0 then os.exit(1) end
