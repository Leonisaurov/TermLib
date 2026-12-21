#!/bin/sh
# G11.4: restore and exercise the native TermLib distribution.
#
#   sh tools/dist_native_check.sh
#
# The artifact is built from this checkout, extracted outside it, installed
# into a clean prefix, relocated, and then used as the ONLY toolchain:
#   - a C project and a Lua project compile and run through bin/luamake,
#   - packages install from a local repository,
#   - bin/luanc-run runs a script,
#   - every bundled application executes on a PTY and draws,
#   - every Lua interpreter is masked: the native flow never invokes one,
#   - the prefix uninstalls back to empty.
# Application *termination* on a key is a separate G11.3 contract, reported
# here but not hidden: an app that does not exit is printed as such.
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
lua tools/dist.lua native-install "$prefix" "$dir"
# Relocation: the whole prefix moves and must keep working.
mv "$prefix" "$prefix-moved"
prefix="$prefix-moved"
echo "== relocated prefix: $prefix"

# Mask every Lua interpreter: the native flow must not invoke one.
ORIG_PATH=$PATH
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

echo "== applications (execute + draw; termination is the G11.3 contract)"
pty="$WORK/pty_check.py"
cat > "$pty" <<'EOF'
import fcntl, os, pty, select, struct, subprocess, sys, termios, time
exe, cwd = sys.argv[1], sys.argv[2]
master, slave = pty.openpty()
fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
env = dict(os.environ, TERM="xterm-256color", COLUMNS="80", LINES="24")
p = subprocess.Popen([exe], stdin=slave, stdout=slave, stderr=slave,
                     close_fds=True, env=env, cwd=cwd)
os.close(slave)
buf = b""
start = time.time()
sent = False
while time.time() - start < 2.5:
    r, _, _ = select.select([master], [], [], 0.05)
    if r:
        try:
            chunk = os.read(master, 65536)
        except OSError:
            chunk = b""
        if not chunk:
            break
        buf += chunk
    if not sent and time.time() - start >= 1.5:
        os.write(master, b"\x11")
        sent = True
alive = p.poll() is None
if alive:
    p.terminate()
    try:
        p.wait(timeout=5)
    except subprocess.TimeoutExpired:
        p.kill(); p.wait()
print("drew=%d bytes exited_on_key=%s" % (len(buf), not alive))
sys.exit(0 if len(buf) > 200 else 1)
EOF
appfail=0
for app in "$prefix"/apps/*; do
  name=$(basename "$app")
  appcwd="$WORK/app-$name"
  mkdir -p "$appcwd"
  if [ "$name" = studio ]; then
    printf 'target("demo")\n set_kind("phony")\n' > "$appcwd/xmake.lua"
  fi
  result=$(python3 "$pty" "$app" "$appcwd" 2>&1) || appfail=1
  echo "  $name: $result"
done
[ "$appfail" -eq 0 ] || { echo "an application did not draw" >&2; exit 1; }

echo "== uninstall"
# The uninstaller is a Lua script from the checkout: run it with the host
# PATH, not the masked one.
PATH="$ORIG_PATH" lua tools/dist.lua native-uninstall "$prefix"
if [ -n "$(find "$prefix" -mindepth 1 -print -quit 2>/dev/null)" ]; then
  echo "prefix not empty after uninstall:" >&2
  find "$prefix" -mindepth 1 | head -10 >&2
  exit 1
fi
echo "native distribution: ok"
