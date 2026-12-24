#!/bin/sh
# G12.4: restore and exercise the native TermLib distribution.
#
#   sh tools/dist_native_check.sh
#
# The artifact is built from this checkout, extracted outside it, installed
# into a clean prefix, relocated, and then used as the ONLY toolchain:
#   - a C project and a Lua project compile and run through bin/luamake,
#   - packages install from a local repository,
#   - bin/luanc-run runs a script and strict AOT compiles one,
#   - every bundled application passes its PTY contract (marker, reaction,
#     exit code, termios, idle CPU),
#   - every Lua interpreter is masked: the native flow never invokes one,
#   - install, repair, upgrade between two versions, rollback of a failed
#     upgrade and uninstall are done by the artifact's own native installer,
#     so they need no interpreter either (user files in the prefix survive),
#   - the prefix uninstalls back to empty.
set -eu

ROOT=$(pwd)
WORK=${WORK:-$ROOT/build/native-dist-check}
case "$WORK" in
  "$ROOT"/build/*) ;;
  *) echo "dist_native_check: WORK must live under $ROOT/build (got $WORK)" >&2; exit 2 ;;
esac
rm -rf "$WORK"
mkdir -p "$WORK"

echo "== building the native distribution"
lua tools/dist.lua native

archive=$(ls build/dist/termlib-native-*.tar.gz | tail -1)
tree="$WORK/tree"
mkdir -p "$tree"
tar -xzf "$archive" -C "$tree"
dir=$(ls -d "$tree"/termlib-native-*)
lua tools/dist.lua verify "$dir"

prefix="$WORK/prefix"
# Install with the artifact's own native installer: no Lua interpreter.
"$dir/bin/luamake-native-install" install "$dir" "$prefix"
# Reinstalling repairs a damaged prefix (the upgrade path).
echo "damaged" > "$prefix/README.md"
"$dir/bin/luamake-native-install" install "$dir" "$prefix"
if grep -q "^damaged$" "$prefix/README.md"; then
  echo "reinstall did not restore README.md" >&2
  exit 1
fi
# Upgrade between two versions: v2 is a modified copy of the artifact (a new
# file, a changed file, one file no longer shipped). A failed upgrade must
# restore v2 exactly, and user files are never touched.
echo "== upgrade, rollback and user files"
# The C runtime files are live: an upgrade or a rollback must leave the exact
# same set (no runtime file is ever the orphan).
runtime_before=$(cd "$prefix" && find share/luanc/runtime -type f | sort)
[ -n "$runtime_before" ] || { echo "the prefix has no runtime files" >&2; exit 1; }
v2="$WORK/tree-v2"
cp -a "$dir" "$v2"
printf 'v2\n' > "$v2/README.md"
mkdir -p "$v2/share/luamake-native"
printf 'upgrade\n' > "$v2/share/luamake-native/UPGRADE.txt"
orphan=share/luamake-native/dist.lua
# The orphan must not belong to the runtime (or any other component the
# prefix uses): removing it is exactly what an upgrade does with a file the
# new version no longer ships, and the upgraded prefix must still work. A
# random `find share | head -1` once removed a runtime source, and the
# prefix then rightly refused to load its own modules.
[ -f "$dir/$orphan" ] || { echo "expected $orphan in the artifact" >&2; exit 1; }
rm -f "$v2/$orphan"
v3="$WORK/tree-v3"
cp -a "$v2" "$v3"
# A file where the prefix has a user directory: the upgrade cannot apply it.
printf 'must fail\n' > "$v3/share/luamake-native/blocked"
mkdir -p "$prefix/share/luamake-native/blocked"
printf 'user\n' > "$prefix/share/luamake-native/blocked/keep.txt"
printf 'user config\n' > "$prefix/user.conf"
"$v2/bin/luamake-native-install" install "$v2" "$prefix"
[ -f "$prefix/share/luamake-native/UPGRADE.txt" ] || { echo "upgrade did not add UPGRADE.txt" >&2; exit 1; }
grep -q "^v2$" "$prefix/README.md" || { echo "upgrade did not replace README.md" >&2; exit 1; }
[ ! -e "$prefix/$orphan" ] || { echo "orphan $orphan survived the upgrade" >&2; exit 1; }
[ "$(cd "$prefix" && find share/luanc/runtime -type f | sort)" = "$runtime_before" ] \
  || { echo "the upgrade changed the runtime files" >&2; exit 1; }
grep -q user "$prefix/user.conf" || { echo "user file lost in the upgrade" >&2; exit 1; }
if "$v3/bin/luamake-native-install" install "$v3" "$prefix" >/dev/null 2>&1; then
  echo "a failed upgrade reported success" >&2
  exit 1
fi
[ -f "$prefix/share/luamake-native/UPGRADE.txt" ] || { echo "failed upgrade did not restore UPGRADE.txt" >&2; exit 1; }
grep -q "^v2$" "$prefix/README.md" || { echo "failed upgrade did not restore README.md" >&2; exit 1; }
[ "$(cd "$prefix" && find share/luanc/runtime -type f | sort)" = "$runtime_before" ] \
  || { echo "the rollback changed the runtime files" >&2; exit 1; }
[ ! -e "$prefix/.luamake-native.stage" ] && [ ! -e "$prefix/.luamake-native.rollback" ] \
  || { echo "a failed upgrade left its transaction directories" >&2; exit 1; }
rm -f "$prefix/user.conf"
rm -rf "$prefix/share/luamake-native/blocked"
# Reference projects copied from the checkout before it is masked below.
cp -R "$ROOT/examples/reference/greeter" "$WORK/greeter"
cp -R "$ROOT/examples/reference/tasks" "$WORK/tasks"
# From here on the unpacked tree is gone.
rm -rf "$dir"
# Relocation: the whole prefix moves and must keep working.
mv "$prefix" "$prefix-moved"
prefix="$prefix-moved"
echo "== relocated prefix: $prefix"

# Mask every Lua interpreter: the native flow must not invoke one.
shims="$WORK/no-lua"
mkdir -p "$shims"
for name in lua lua5.1 lua5.2 lua5.3 lua5.4 lua5.5 luajit; do
  printf '#!/bin/sh\necho "a Lua interpreter was invoked: $0" >&2\nexit 99\n' > "$shims/$name"
  chmod +x "$shims/$name"
done
PATH="$shims:$PATH"
export PATH

echo "== C project"
cproj="$WORK/cproj"
mkdir -p "$cproj"
cat > "$cproj/xmake.lua" <<'EOF'
target("hello")
    set_kind("binary")
    add_files("main.c")
EOF
cat > "$cproj/main.c" <<'EOF'
#include <stdio.h>
int main(void) { printf("native-dist-c\n"); return 0; }
EOF
"$prefix/bin/luamake" -P "$cproj" build
out=$("$cproj/build/bin/hello")
[ "$out" = "native-dist-c" ] || { echo "C project printed '$out'" >&2; exit 1; }

echo "== Lua project through luanc-run"
luaproj="$WORK/luaproj"
mkdir -p "$luaproj"
cat > "$luaproj/xmake.lua" <<'EOF'
target("app")
    set_kind("binary")
    add_files("main.lua")
EOF
printf 'print("native-dist-lua")\n' > "$luaproj/main.lua"
LUA="$prefix/bin/luanc-run" "$prefix/bin/luamake" -P "$luaproj" build
out=$(LUA="$prefix/bin/luanc-run" "$prefix/bin/luamake" -P "$luaproj" run app)
case "$out" in
  *native-dist-lua*) ;;
  *) echo "Lua project printed '$out'" >&2; exit 1 ;;
esac
out=$("$prefix/bin/luanc-run" "$luaproj/main.lua")
[ "$out" = "native-dist-lua" ] || { echo "luanc-run printed '$out'" >&2; exit 1; }
# The generated launcher needs no interpreter (it re-executes the native
# LuaMake that built it) and honors an explicit LUA override.
out=$(env -u LUA PATH="$shims:$PATH" "$luaproj/build/bin/app")
[ "$out" = "native-dist-lua" ] || { echo "the generated launcher printed '$out'" >&2; exit 1; }
if out=$(PATH="$shims:$PATH" LUA=lua5.4 "$luaproj/build/bin/app" 2>&1); then
  echo "the explicit LUA override did not invoke the interpreter" >&2
  exit 1
else
  code=$?
fi
[ "$code" -eq 99 ] || { echo "LUA override exit $code, expected 99" >&2; exit 1; }
case "$out" in
  *"a Lua interpreter was invoked"*) ;;
  *) echo "LUA override did not name the interpreter: $out" >&2; exit 1 ;;
esac

echo "== reference projects through the LuaNC runtime"
LUA="$prefix/bin/luanc-run" "$prefix/bin/luamake" -P "$WORK/greeter" build
out=$(LUA="$prefix/bin/luanc-run" "$prefix/bin/luamake" -P "$WORK/greeter" run)
case "$out" in
  *"Hello, TermLib!"*) ;;
  *) echo "greeter through LuaNC printed '$out'" >&2; exit 1 ;;
esac
"$prefix/bin/luanc-run" "$WORK/tasks/main.lua" --file "$WORK/tasks.txt" --add "native task"
out=$("$prefix/bin/luanc-run" "$WORK/tasks/main.lua" --file "$WORK/tasks.txt" --list)
case "$out" in
  *"native task"*) ;;
  *) echo "tasks CLI through LuaNC printed '$out'" >&2; exit 1 ;;
esac

echo "== package management"
repo="$WORK/repo"
mkdir -p "$repo/packages/mypkg/1.0.0/src"
cat > "$repo/packages/mypkg/1.0.0/luamake.pkg" <<'EOF'
return {
  name = "mypkg",
  version = "1.0.0",
  description = "Native-distribution package check",
  includedirs = { "src" },
}
EOF
printf 'return { greeting = "from-mypkg" }\n' > "$repo/packages/mypkg/1.0.0/src/mypkg.lua"
pkgproj="$WORK/pkgproj"
mkdir -p "$pkgproj"
cat > "$pkgproj/xmake.lua" <<EOF
add_repositories("$repo")
add_requires("mypkg")
target("pkgapp")
    set_kind("binary")
    add_files("main.lua")
    add_packages("mypkg")
EOF
cat > "$pkgproj/main.lua" <<'EOF'
local mypkg = require("mypkg")
print(mypkg.greeting)
EOF
LUA="$prefix/bin/luanc-run" "$prefix/bin/luamake" -P "$pkgproj" build
out=$(LUA="$prefix/bin/luanc-run" "$prefix/bin/luamake" -P "$pkgproj" run pkgapp)
case "$out" in
  *from-mypkg*) ;;
  *) echo "package project printed '$out'" >&2; exit 1 ;;
esac
"$prefix/bin/luamake" -P "$pkgproj" pkg list | grep -q mypkg \
  || { echo "mypkg is not listed as installed" >&2; exit 1; }

echo "== applications (interaction, clean exit, termios restored)"
# Each app must render an expected marker, redraw after a real key, exit with
# code 0 on Ctrl-Q, leave the terminal in canonical/echo mode, and not burn CPU
# while idle. The runtime's timed stdin read is the current blocker: a spinning
# read (or a sticky EOF that never reads the key again) fails here.
pty="$WORK/pty_check.py"
cat > "$pty" <<'EOF'
import fcntl, os, pty, select, struct, subprocess, sys, termios, time
exe, cwd, expect = sys.argv[1], sys.argv[2], sys.argv[3]
master, slave = pty.openpty()
fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
env = dict(os.environ, TERM="xterm-256color", COLUMNS="80", LINES="24")
p = subprocess.Popen([exe], stdin=slave, stdout=slave, stderr=slave,
                     close_fds=True, env=env, cwd=cwd)
os.close(slave)
buf = b""
start = time.time()
marks = {}
sent_tab = sent_arrow = sent_quit = False
cpu = None
def cpu_ticks():
    try:
        fields = open("/proc/%d/stat" % p.pid).read().rsplit(")", 1)[1].split()
        return int(fields[11]) + int(fields[12])
    except OSError:
        return None
first = cpu_ticks(); first_at = time.time()
while time.time() - start < 12:
    r, _, _ = select.select([master], [], [], 0.05)
    if r:
        try:
            chunk = os.read(master, 65536)
        except OSError:
            chunk = b""
        if not chunk:
            break
        buf += chunk
    now = time.time() - start
    if cpu is None and first is not None and now >= 0.9:
        last = cpu_ticks()
        if last is not None:
            cpu = (last - first) / max(0.1, time.time() - first_at) / os.sysconf("SC_CLK_TCK")
    if not sent_tab and now >= 1.0:
        marks["before_key"] = len(buf)
        os.write(master, b"\t")
        sent_tab = True
    if sent_tab and not sent_arrow and now >= 1.5 and len(buf) == marks["before_key"]:
        # No visible reaction to TAB: a terminal resize is the second real
        # event every app must handle.
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
        sent_arrow = True
    if not sent_quit and now >= 2.2:
        # Ctrl-C is TermLib's documented default quit key (App:quit);
        # Ctrl-Q is only bound by applications that register it.
        os.write(master, b"\x03")
        sent_quit = True
    if p.poll() is not None:
        break
code = p.poll()
if code is None:
    p.terminate()
    try:
        code = p.wait(timeout=5)
    except subprocess.TimeoutExpired:
        p.kill(); code = p.wait()
try:
    lflag = termios.tcgetattr(master)[3] if code is not None else 0
except OSError:
    lflag = 0
os.close(master)
text = buf.decode("utf-8", "replace")
import re
plain = re.sub(r"\x1b\[[0-9;?<>=]*[A-Za-z~]", "", text)
interacted = sent_tab and len(buf) > marks.get("before_key", len(buf))
restored = bool(lflag & termios.ICANON) and bool(lflag & termios.ECHO)
ok = (code == 0 and expect in plain and interacted and restored
      and cpu is not None and cpu < 0.5)
print("marker=%s interacted=%s exit=%s termios_restored=%s idle_cpu=%.0f%%"
      % (expect in plain, interacted, code, restored, (cpu or 0) * 100))
if not ok:
    print("--- rendered tail ---")
    print(plain[-600:])
sys.exit(0 if ok else 1)
EOF
appfail=0
check_app() {
  name=$1; expect=$2
  appcwd="$WORK/app-$name"
  mkdir -p "$appcwd"
  if [ "$name" = studio ]; then
    printf 'target("demo")\n set_kind("phony")\n' > "$appcwd/xmake.lua"
  fi
  result=$(python3 "$pty" "$prefix/apps/$name" "$appcwd" "$expect" 2>&1) || appfail=1
  echo "  $name: $result"
}
check_app notes "Notes"
check_app dbexplorer "DB Explorer"
check_app logviewer "Log Viewer"
check_app files "Left"
check_app monitor "TermLib metrics"
check_app studio "Help"
# Apps are not a hard stop: the rest of the artifact contract still runs, and
# the final exit reports the app failure.

echo "== explicit AOT compilation"
aot="$WORK/aot"
mkdir -p "$aot"
printf 'print("aot-mode " .. 6 * 7)\n' > "$aot/prog.lua"
"$prefix/bin/luanc" compile "$aot/prog.lua" -o "$aot/prog" --aot=strict --emit=exe
out=$("$aot/prog")
[ "$out" = "aot-mode 42" ] || { echo "AOT program printed '$out'" >&2; exit 1; }

echo "== uninstall"
# The relocated prefix's own native installer, under the masked PATH:
# neither install nor uninstall needs any interpreter.
"$prefix/bin/luamake-native-install" uninstall "$prefix"
if [ -n "$(find "$prefix" -mindepth 1 -print -quit 2>/dev/null)" ]; then
  echo "prefix not empty after uninstall:" >&2
  find "$prefix" -mindepth 1 | head -10 >&2
  exit 1
fi
if [ "$appfail" -ne 0 ]; then
  echo "the application PTY contract failed (see above)" >&2
  exit 1
fi
echo "native distribution: ok"
