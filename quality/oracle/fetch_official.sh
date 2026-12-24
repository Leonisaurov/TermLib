#!/bin/sh
# Fetch and verify the official Lua test suite pinned in OFFICIAL.lock.
# Usage: quality/oracle/fetch_official.sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
quality=$(CDPATH= cd -- "$here/.." && pwd)
url=https://www.lua.org/tests/lua-5.4.9-tests.tar.gz
want=7d971845f545ffc09fbb3128a86b2c6524161c70d0fdf0154a16e8c00c343fca
dest="$quality/.work/official"
mkdir -p "$dest"
if [ ! -f "$dest/lua-5.4.9-tests.tar.gz" ]; then
  curl -fsSL --max-time 120 -o "$dest/lua-5.4.9-tests.tar.gz" "$url"
fi
got=$(sha256sum "$dest/lua-5.4.9-tests.tar.gz" | cut -d' ' -f1)
if [ "$got" != "$want" ]; then
  echo "official suite hash mismatch: got $got want $want" >&2
  exit 1
fi
rm -rf "$dest/lua-5.4.9-tests"
tar -xzf "$dest/lua-5.4.9-tests.tar.gz" -C "$dest"
echo "official Lua 5.4.9 test suite ready in $dest/lua-5.4.9-tests"
