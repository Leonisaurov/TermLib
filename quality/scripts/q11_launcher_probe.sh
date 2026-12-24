#!/bin/sh
# Q11 independent QA-020 probe. Repeats the launcher default/override checks
# outside the product's own contract script, using the artifact that the
# product's contract build left in the materialized product tree.
set -eu
product=${PRODUCT_ROOT:?PRODUCT_ROOT is required}
tmp=${QUALITY_TMP:?QUALITY_TMP is required}
shims="$tmp/qa020-shims"
rm -rf "$shims"
mkdir -p "$shims"
for name in lua lua5.1 lua5.2 lua5.3 lua5.4 lua5.5 luajit; do
  printf '#!/bin/sh\necho "a Lua interpreter was invoked: $0" >&2\nexit 99\n' > "$shims/$name"
  chmod +x "$shims/$name"
done
probe="$product/build/native/launcher-probe"
launcher="$probe/build/bin/hello"
[ -x "$launcher" ] || { echo "FAIL missing launcher artifact: $launcher" >&2; exit 1; }

out=$(cd "$probe" && env -u LUA PATH="$shims:$PATH" ./build/bin/hello 2>&1) || {
  code=$?
  echo "FAIL default launch exited $code: $out" >&2
  exit 1
}
if [ "$out" != "launcher-ok" ]; then
  echo "FAIL default launch printed: $out" >&2
  exit 1
fi
echo "PASS default launch with interpreters masked and LUA unset: launcher-ok"

set +e
err=$(cd "$probe" && PATH="$shims:$PATH" LUA=lua5.4 ./build/bin/hello 2>&1)
code=$?
set -e
if [ "$code" -ne 99 ]; then
  echo "FAIL explicit LUA override exited $code, expected 99: $err" >&2
  exit 1
fi
case "$err" in
  *"a Lua interpreter was invoked"*) ;;
  *) echo "FAIL explicit LUA override did not name the interpreter: $err" >&2; exit 1 ;;
esac
echo "PASS explicit LUA=lua5.4 override invokes the requested interpreter (exit 99)"
echo "QA-020 independent launcher probe PASS"
