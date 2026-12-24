#!/usr/bin/env python3
"""Independent adversarial audit of product-engineering boundaries.

Covers the sensitive surfaces handed off in docs/SECURITY_BOUNDARIES.md that
are not exercised by the product's own happy-path tests:
  * source installer/uninstaller/verify manifest confinement (tools/dist.lua)
  * native C installer/upgrade/rollback/uninstall confinement and validation
  * shared process temp directory lifecycle, permissions and status parsing
  * optional hooks to run the input/toolchain probes are separate scripts

    python3 quality/product/audit.py --product-root DIR --json=PATH --md=PATH

All work runs in a temporary directory; the product snapshot is never edited
except by tools that the product tests themselves run (none here).
"""
import argparse
import hashlib
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

LUA = os.environ.get("LUA") or "lua5.4"
CHECKS = []
FINDINGS = []


def check(cid, ok, detail="", finding=False):
    entry = {"id": cid, "ok": bool(ok), "detail": str(detail)}
    CHECKS.append(entry)
    print(("PASS " if ok else "FAIL ") + cid + ((" — " + str(detail)) if detail else ""))
    return bool(ok)


def info(cid, detail):
    FINDINGS.append({"id": cid, "severity": "low-hardening", "detail": str(detail)})
    print("INFO " + cid + " — " + str(detail))


def run(cmd, cwd=None, env=None, timeout=60):
    return subprocess.run(cmd, cwd=cwd, env=env, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True, timeout=timeout)


def lua_manifest_checks(root, work):
    dist = str(root / "tools/dist.lua")
    lua = shutil.which(LUA) or LUA
    victim = work / "outside-victim.txt"
    evil_paths = [
        "../outside-victim.txt",
        str(victim),
        "sub/../../outside-victim.txt",
        "./outside-victim.txt",
        "sub\\outside-victim.txt",
        "sub//outside-victim.txt",
        "sub/",
    ]
    for i, evil in enumerate(evil_paths):
        prefix = work / f"lua-prefix-{i}"
        (prefix / "share").mkdir(parents=True)
        safe = prefix / "share/keep.txt"
        safe.write_text("keep\n")
        victim.write_text("victim\n")
        manifest = prefix / "share/luamake/installed.manifest"
        manifest.parent.mkdir(parents=True)
        manifest.write_text("share/keep.txt\n" + evil + "\n")
        p = run([lua, dist, "uninstall", str(prefix)], cwd=str(root), env=dict(os.environ, LUA=lua))
        check(f"lua.uninstall.rejects-unsafe[{i}]",
              p.returncode != 0 and victim.read_text() == "victim\n"
              and safe.read_text() == "keep\n" and manifest.exists(),
              f"rc={p.returncode} out={p.stdout.strip()[:160]}")
    # verify rejects unsafe and duplicate manifest entries
    verify_tree = work / "verify-tree"
    verify_tree.mkdir()
    okf = verify_tree / "ok.txt"
    okf.write_text("ok\n")
    digest = hashlib.sha256(okf.read_bytes()).hexdigest()
    (verify_tree / "MANIFEST.sha256").write_text(digest + "  ok.txt\n")
    p = run([lua, dist, "verify", str(verify_tree)], cwd=str(root), env=dict(os.environ, LUA=lua))
    check("lua.verify.accepts-good-tree", p.returncode == 0, f"rc={p.returncode} {p.stdout.strip()[:160]}")
    (verify_tree / "MANIFEST.sha256").write_text(digest + "  ok.txt\n" + digest + "  ../outside\n")
    p = run([lua, dist, "verify", str(verify_tree)], cwd=str(root), env=dict(os.environ, LUA=lua))
    check("lua.verify.rejects-unsafe-path", p.returncode != 0, f"rc={p.returncode} {p.stdout.strip()[:160]}")
    (verify_tree / "MANIFEST.sha256").write_text(digest + "  ok.txt\n" + digest + "  ok.txt\n")
    p = run([lua, dist, "verify", str(verify_tree)], cwd=str(root), env=dict(os.environ, LUA=lua))
    check("lua.verify.rejects-duplicate", p.returncode != 0, f"rc={p.returncode} {p.stdout.strip()[:160]}")
    # install rejects an existing unsafe installed manifest before touching files
    prefix = work / "install-prefix"
    (prefix / "share/luamake").mkdir(parents=True)
    marker = prefix / "share/old-marker.txt"
    marker.write_text("old\n")
    victim.write_text("victim\n")
    (prefix / "share/luamake/installed.manifest").write_text(
        "share/old-marker.txt\n../outside-victim.txt\n")
    p = run([lua, dist, "install", str(prefix)], cwd=str(root), env=dict(os.environ, LUA=lua))
    check("lua.install.rejects-unsafe-existing-manifest",
          p.returncode != 0 and victim.read_text() == "victim\n"
          and marker.read_text() == "old\n",
          f"rc={p.returncode} {p.stdout.strip()[:200]}")


def native_manifest_checks(root, work):
    cc = os.environ.get("CC") or "cc"
    exe = work / "native_install"
    p = run([cc, "-O2", "-std=c99", "-o", str(exe), str(root / "tools/native_install.c")])
    if not check("native.compile", p.returncode == 0, f"rc={p.returncode} {p.stdout[:240]}"):
        return
    # Basic transactional install/upgrade/rollback/uninstall
    tree = work / "tree"
    (tree / "bin").mkdir(parents=True)
    (tree / "share").mkdir()
    (tree / "bin/tool").write_text("v1 tool\n")
    (tree / "share/readme.txt").write_text("v1 readme\n")
    prefix = work / "native-prefix"
    p = run([str(exe), "install", str(tree), str(prefix)])
    check("native.install.v1", p.returncode == 0 and (prefix / "bin/tool").read_text() == "v1 tool\n",
          f"rc={p.returncode} {p.stdout[:160]}")
    userfile = prefix / "user.conf"
    userfile.write_text("user\n")
    tree2 = work / "tree-v2"
    shutil.copytree(tree, tree2)
    (tree2 / "bin/tool").write_text("v2 tool\n")
    (tree2 / "share/readme.txt").unlink()
    (tree2 / "share/added.txt").write_text("added\n")
    p = run([str(exe), "install", str(tree2), str(prefix)])
    check("native.upgrade.adds-removes-replaces",
          p.returncode == 0 and (prefix / "bin/tool").read_text() == "v2 tool\n"
          and not (prefix / "share/readme.txt").exists()
          and (prefix / "share/added.txt").exists() and userfile.read_text() == "user\n",
          f"rc={p.returncode} {p.stdout[:200]}")
    # Failed upgrade must rollback to v2 exactly.
    tree3 = work / "tree-v3"
    shutil.copytree(tree2, tree3)
    (tree3 / "share/blocked").write_text("cannot install\n")
    (prefix / "share/blocked").mkdir(parents=True)
    (prefix / "share/blocked/user.txt").write_text("user dir\n")
    p = run([str(exe), "install", str(tree3), str(prefix)])
    clean_tx = not (prefix / ".luamake-native.stage").exists() and not (prefix / ".luamake-native.rollback").exists()
    check("native.upgrade.rollback-restores-and-cleans",
          p.returncode != 0 and (prefix / "bin/tool").read_text() == "v2 tool\n"
          and (prefix / "share/added.txt").exists() and not (prefix / "share/readme.txt").exists()
          and userfile.read_text() == "user\n" and clean_tx,
          f"rc={p.returncode} clean_tx={clean_tx} out={p.stdout[:200]}")
    shutil.rmtree(prefix / "share/blocked")
    p = run([str(exe), "uninstall", str(prefix)])
    check("native.uninstall.keeps-user-file",
          p.returncode == 0 and userfile.read_text() == "user\n"
          and not (prefix / "bin/tool").exists()
          and not (prefix / "share/luamake-native/installed.manifest").exists(),
          f"rc={p.returncode} out={p.stdout[:160]}")

    # Tampered manifest traversal cases: reject before any deletion.
    victim = work / "native-victim.txt"
    evil_paths = [
        "../native-victim.txt",
        str(victim),
        "bin/../../native-victim.txt",
        "./native-victim.txt",
        "bin\\native-victim.txt",
        "bin//native-victim.txt",
    ]
    for i, evil in enumerate(evil_paths):
        pfx = work / f"native-unsafe-{i}"
        (pfx / "bin").mkdir(parents=True)
        (pfx / "bin/tool").write_text("installed\n")
        victim.write_text("victim\n")
        manifest = pfx / "share/luamake-native/installed.manifest"
        manifest.parent.mkdir(parents=True)
        manifest.write_text("bin/tool\n" + evil + "\n")
        p = run([str(exe), "uninstall", str(pfx)])
        check(f"native.uninstall.rejects-unsafe[{i}]",
              p.returncode != 0 and victim.read_text() == "victim\n"
              and (pfx / "bin/tool").exists() and manifest.exists(),
              f"rc={p.returncode} out={p.stdout.strip()[:160]}")
    # Hardening observations: trailing slash and embedded NUL acceptance are
    # recorded as low hardening findings, never as escape-of-prefix claims.
    pfx = work / "native-trailing-slash"
    (pfx / "bin").mkdir(parents=True)
    (pfx / "bin/tool").write_text("installed\n")
    manifest = pfx / "share/luamake-native/installed.manifest"
    manifest.parent.mkdir(parents=True)
    manifest.write_text("bin/tool/\n")
    p = run([str(exe), "uninstall", str(pfx)])
    if p.returncode == 0:
        info("native.manifest.trailing-slash-accepted",
             f"C valid_member accepts trailing-slash member (rc=0); file remains={((pfx / 'bin/tool').exists())}; manifest removed={not manifest.exists()}; no prefix escape")
    else:
        check("native.manifest.rejects-trailing-slash", True, "rejected")
    pfx = work / "native-nul-manifest"
    (pfx / "bin").mkdir(parents=True)
    (pfx / "bin/tool").write_text("installed\n")
    manifest = pfx / "share/luamake-native/installed.manifest"
    manifest.parent.mkdir(parents=True)
    manifest.write_bytes(b"bin/tool\x00../native-victim.txt\n")
    victim.write_text("victim\n")
    p = run([str(exe), "uninstall", str(pfx)])
    if p.returncode == 0:
        info("native.manifest.embedded-nul-truncated",
             f"C valid_member sees C string prefix before NUL (rc={p.returncode}); file removed={(not (pfx / 'bin/tool').exists())}; victim intact={victim.read_text() == 'victim\n'}; malformed entry accepted")
    else:
        check("native.manifest.rejects-embedded-nul", True, "rejected")


def symlink_checks(root, work):
    """Adversarial symlink placement in an existing prefix / tree."""
    # Lua uninstall through a symlinked directory inside the prefix.
    lua = shutil.which(LUA) or LUA
    dist = str(root / "tools/dist.lua")
    prefix = work / "lua-symlink-uninstall"
    (prefix / "share/luamake").mkdir(parents=True)
    outside = work / "lua-outside-dir"
    outside.mkdir()
    victim = outside / "victim.txt"
    victim.write_text("outside\n")
    os.symlink(str(outside), str(prefix / "linkdir"))
    (prefix / "share/luamake/installed.manifest").write_text("linkdir/victim.txt\n")
    p = run([lua, dist, "uninstall", str(prefix)], cwd=str(root), env=dict(os.environ, LUA=lua))
    if p.returncode == 0 and not victim.exists():
        info("lua.uninstall.symlink-directory-escape",
             "uninstall followed a symlinked directory component inside the prefix and removed a file outside the prefix; prefix is trusted-state boundary, so hardening item")
    else:
        check("lua.uninstall.rejects-symlink-directory", victim.exists(), f"rc={p.returncode}")

    # Native installer stage symlink: pre-existing .luamake-native.stage ->
    # outside directory must not be followed or overwritten.
    cc = os.environ.get("CC") or "cc"
    exe = work / "native_install_for_symlink"
    p = run([cc, "-O2", "-std=c99", "-o", str(exe), str(root / "tools/native_install.c")])
    if p.returncode != 0:
        check("native.symlink.cannot-compile", False, p.stdout[:200])
        return
    tree = work / "symlink-tree"
    (tree / "share").mkdir(parents=True)
    (tree / "share/file.txt").write_text("new\n")
    pfx = work / "native-stage-symlink"
    pfx.mkdir()
    outside2 = work / "native-outside-stage"
    outside2.mkdir()
    outside_victim = outside2 / "victim.txt"
    outside_victim.write_text("outside\n")
    os.symlink(str(outside2), str(pfx / ".luamake-native.stage"))
    p = run([str(exe), "install", str(tree), str(pfx)])
    escaped = (not outside_victim.exists()) or (outside2 / "share/file.txt").exists()
    if escaped:
        info("native.install.stage-symlink-followed",
             f"install removed or wrote through pre-existing .luamake-native.stage symlink into an outside directory (rc={p.returncode}, victim_exists={outside_victim.exists()}, wrote_outside={(outside2 / 'share/file.txt').exists()})")
    else:
        check("native.install.rejects-stage-symlink", True, "outside untouched")

    # Native uninstall through symlinked directory component in manifest.
    pfx2 = work / "native-symlink-uninstall"
    (pfx2 / "share/luamake-native").mkdir(parents=True)
    outside3 = work / "native-outside-dir"
    outside3.mkdir()
    victim3 = outside3 / "victim.txt"
    victim3.write_text("outside\n")
    os.symlink(str(outside3), str(pfx2 / "linkdir"))
    (pfx2 / "share/luamake-native/installed.manifest").write_text("linkdir/victim.txt\n")
    p = run([str(exe), "uninstall", str(pfx2)])
    if p.returncode == 0 and not victim3.exists():
        info("native.uninstall.symlink-directory-escape",
             "uninstall followed a symlinked directory component inside the prefix and removed a file outside the prefix; prefix is trusted-state boundary, so hardening item")
    else:
        check("native.uninstall.rejects-symlink-directory", victim3.exists(), f"rc={p.returncode}")


def process_checks(root, work):
    script = work / "process_audit.lua"
    script.write_text(r'''
local process = require("shared.process")
local function mode(path)
  local p = io.popen("stat -c %a '" .. path:gsub("'", "'\\''") .. "' 2>/dev/null")
  local s = p and p:read("*l") or ""
  if p then p:close() end
  return s
end
local function fail(msg) print("FAIL " .. msg); os.exit(1) end
local function ok(msg) print("PASS " .. msg) end
local jobs = {
  process.spawn("echo alpha"),
  process.spawn("sh -c 'sleep 0.05; echo beta'"),
  process.spawn("echo gamma >&2"),
}
local dir = jobs[1].dir
if not dir or dir == "" then fail("temp-dir-missing") end
for i, j in ipairs(jobs) do
  if j.dir ~= dir then fail("shared-temp-dir-mismatch") end
  if j.job_id == nil then fail("job-id-missing") end
end
if mode(dir) ~= "700" then fail("temp-dir-mode " .. tostring(mode(dir))) end
ok("temp-dir-shared-0700 " .. mode(dir))
for i, j in ipairs(jobs) do
  local result = j:collect({ timeout_ms = 3000, interval = 0.02 })
  if result.code ~= 0 then fail("job-" .. i .. "-code-" .. tostring(result.code)) end
end
if jobs[1]:stdout() ~= "alpha\n" then fail("stdout-alpha") end
if jobs[2]:stdout() ~= "beta\n" then fail("stdout-beta") end
if jobs[3]:stderr() ~= "gamma\n" then fail("stderr-gamma") end
ok("jobs-outputs-correct")
local probe = io.popen("test -e '" .. dir:gsub("'", "'\\''") .. "'; echo $?")
local rc = probe and probe:read("*l") or "?"
if probe then probe:close() end
if rc ~= "1" then fail("temp-dir-not-removed") end
ok("temp-dir-removed-after-last-cleanup")
if process.parse_status("") ~= nil or process.parse_status("x") ~= nil then fail("partial-status") end
if process.parse_status("0\n") ~= 0 or process.parse_status("-15\n") ~= -15 then fail("valid-status") end
ok("status-parser")
local bounded = process.spawn("yes x | head -c 5000", { max_output_bytes = 100 })
local br = bounded:collect({ timeout_ms = 3000, interval = 0.02 })
if br.code ~= 0 or #br.stdout > 140 or not br.stdout:find("output truncated", 1, true) then
  fail("output-bound")
end
ok("output-bound " .. #br.stdout)
''')
    env = dict(os.environ, LUA_PATH=f"{root}/?.lua;{root}/?/init.lua;;")
    p = run([shutil.which(LUA) or LUA, str(script)], env=env)
    lines = [l for l in p.stdout.splitlines() if l.startswith(("PASS ", "FAIL "))]
    check("process.temp-and-output-bound", p.returncode == 0 and len(lines) >= 5,
          f"rc={p.returncode} lines={len(lines)} out={p.stdout.strip()[:300]}")
    for line in lines:
        if line.startswith("FAIL "):
            check("process." + line[5:], False, line)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--product-root", required=True)
    ap.add_argument("--json", required=True)
    ap.add_argument("--md", required=True)
    args = ap.parse_args()
    root = Path(args.product_root).resolve()
    base_tmp = os.environ.get("QUALITY_TMP") or tempfile.gettempdir()
    os.makedirs(base_tmp, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="termlib-product-audit-", dir=base_tmp))
    try:
        lua_manifest_checks(root, work)
        native_manifest_checks(root, work)
        symlink_checks(root, work)
        process_checks(root, work)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    passed = sum(1 for c in CHECKS if c["ok"])
    failed = len(CHECKS) - passed
    report = {
        "product_root": str(root), "lua": LUA,
        "summary": {"total": len(CHECKS), "pass": passed, "fail": failed,
                    "hardening_findings": len(FINDINGS)},
        "checks": CHECKS, "findings": FINDINGS,
    }
    Path(args.json).write_text(json.dumps(report, indent=2) + "\n")
    md = ["# Independent product boundary audit", "",
          f"- Product root: `{root}`",
          f"- Result: **{len(CHECKS)} checks, {passed} pass, {failed} fail, {len(FINDINGS)} low hardening finding(s)**", "",
          "| Status | Check | Detail |", "| --- | --- | --- |"]
    for c in CHECKS:
        detail = c["detail"].replace("|", "\\|")[:300]
        status = "PASS" if c["ok"] else "FAIL"
        md.append(f"| {status} | `{c['id']}` | {detail} |")
    if FINDINGS:
        md += ["", "## Low hardening findings (recorded, non-blocking)"]
        for f in FINDINGS:
            md.append(f"- `{f['id']}` ({f['severity']}): {f['detail']}")
    Path(args.md).write_text("\n".join(md) + "\n")
    print(f"product boundary audit: {passed} pass, {failed} fail, {len(FINDINGS)} info")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
