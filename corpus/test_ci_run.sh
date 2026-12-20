#!/bin/sh
# Regression tests for corpus/ci_run.sh, runnable on any host with git and sh
# (the corpus workflow runs it in CI before any campaign):
#
#   sh corpus/test_ci_run.sh
#
# They reproduce the failures found in run 50519693055 and the ones an
# external review flagged: doubled absolute paths, silent fallback to HEAD,
# a runner failure hidden by tee, and a campaign with zero real builds
# passing as a calibration. No network, no Xmake, no project is cloned: the
# interpreter and the reference Xmake are controlled fakes.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
pass=0
fail=0

check() { # name expected actual
  if [ "$2" = "$3" ]; then
    pass=$((pass + 1))
    echo "ok - $1"
  else
    fail=$((fail + 1))
    echo "FAIL - $1: expected [$2] got [$3]"
  fi
}

contains() { # name needle haystack
  case $3 in
    *"$2"*) pass=$((pass + 1)); echo "ok - $1" ;;
    *) fail=$((fail + 1)); echo "FAIL - $1: [$2] not in [$3]" ;;
  esac
}

setup() { # name -> prints the sandbox directory
  d=$TMP/$1
  mkdir -p "$d/bin" "$d/corpus" "$d/build/xmake-ref"
  cp "$ROOT/corpus/ci_run.sh" "$d/corpus/ci_run.sh"
  printf 'target("noop")\n' > "$d/xmake.lua"
  git -C "$d" init -q
  printf '#!/bin/sh\nexit 0\n' > "$d/build/xmake-ref/xmake-bundle-v3.1.3.linux.x86_64"
  chmod +x "$d/build/xmake-ref/xmake-bundle-v3.1.3.linux.x86_64"
  # A controlled interpreter: the manifest stage prints FAKE_TSV, the runner
  # exits FAKE_RUNNER_EXIT (optionally writing results), the summary prints
  # FAKE_BUILT.
  cat > "$d/bin/lua" <<'EOF'
#!/bin/sh
case "$*" in
  *external_runner.lua*)
    echo "$*" >> runner-args
    if [ "${FAKE_RESULTS:-0}" = 1 ]; then
      mkdir -p build/corpus/g5
      printf 'return { { name = "a", class = "%s" } }\n' "${FAKE_CLASS:-equivalent-build}" \
        > build/corpus/g5/results.lua
    fi
    exit "${FAKE_RUNNER_EXIT:-0}" ;;
  *corpus.harness*) echo "${FAKE_BUILT:-0}" ;;
  *-e*) [ -n "${FAKE_TSV:-}" ] && printf '%s\n' "$FAKE_TSV"; exit 0 ;;
  *) exit 0 ;;
esac
EOF
  chmod +x "$d/bin/lua"
  echo "$d"
}

run_ci() { # dir [env assignments...] -> prints the exit code
  d=$1
  shift
  ( cd "$d" && env PATH="$d/bin:$PATH" "$@" sh corpus/ci_run.sh > "$d/out.log" 2>&1 )
  echo $?
}

# 1. A failing runner is not hidden by the log/tee step.
d=$(setup exit-propagation)
check "runner exit 7 propagates" 7 "$(run_ci "$d" FAKE_RUNNER_EXIT=7)"

# 2. A runner that succeeds without producing results is a failure.
d=$(setup no-results)
check "no results is exit 1" 1 "$(run_ci "$d")"

# 3. Results and the calibration gate satisfied.
d=$(setup gate-ok)
check "calibration ok is exit 0" 0 "$(run_ci "$d" FAKE_RESULTS=1 FAKE_CLASS=equivalent-build REQUIRE_BUILDS=1 FAKE_BUILT=1)"
check "results are published" 0 "$(ls "$d/build/corpus/ci-results-shard-1.lua" >/dev/null 2>&1; echo $?)"
contains "the runner got the gate" "--require-builds 1" "$(cat "$d/runner-args")"

# 4. A project built only by luamake is not Xmake-buildable: zero real builds
#    fails a calibration instead of passing as an empty success.
d=$(setup gate-zero)
check "zero Xmake-buildable fails" 3 "$(run_ci "$d" FAKE_RESULTS=1 FAKE_CLASS=divergent REQUIRE_BUILDS=1)"
d=$(setup gate-zero-summary)
check "independent re-read of results fails" 3 "$(run_ci "$d" FAKE_RESULTS=1 FAKE_CLASS=equivalent-build REQUIRE_BUILDS=1 FAKE_BUILT=0)"

# 5. Missing reference Xmake is an infrastructure error, before any project.
d=$(setup no-xmake)
rm -f "$d/build/xmake-ref/xmake-bundle-v3.1.3.linux.x86_64"
check "missing Xmake is exit 2" 2 "$(run_ci "$d")"

# 6. Not a git checkout: refuse to run.
d=$(setup not-a-repo)
rm -rf "$d/.git"
check "not a checkout is exit 2" 2 "$(run_ci "$d")"

# 7. The clone directory is absolute exactly once (run 50519693055 doubled it).
d=$(setup path)
TSV=$(printf 'proj\thttps://example.invalid/proj.git\tdeadbeef')
run_ci "$d" DRY_RUN=1 "FAKE_TSV=$TSV" >/dev/null
entries=$d/build/corpus/g9_entries_shard1.lua
contains "absolute clone dir" "dir = \"$d/build/corpus/external-g5/proj\"" "$(cat "$entries")"
case $(cat "$entries") in
  *"$d/build/corpus/external-g5/$d"*)
    fail=$((fail + 1)); echo "FAIL - the root is prefixed twice" ;;
  *)
    pass=$((pass + 1)); echo "ok - the root is not prefixed twice" ;;
esac

# 8. A shard beyond the requested shard count is a no-op, not a failure
#    (a single-shard calibration still runs the fixed four-shard matrix).
d=$(setup unused-shard)
check "an unused shard exits 0" 0 "$(run_ci "$d" SHARD=2 SHARDS=1)"

# 9. ONLY is a comma-separated list of substrings: one dispatch re-runs
#    several projects and nothing else.
d=$(setup only-list)
TSV=$(printf 'a_one\thttps://example.invalid/one.git\t1\nb_two\thttps://example.invalid/two.git\t2\nc_three\thttps://example.invalid/three.git\t3')
run_ci "$d" DRY_RUN=1 "FAKE_TSV=$TSV" ONLY=one,three >/dev/null
entries=$d/build/corpus/g9_entries_shard1.lua
contains "ONLY keeps the first match" 'name = "a_one"' "$(cat "$entries")"
contains "ONLY keeps the second match" 'name = "c_three"' "$(cat "$entries")"
case $(cat "$entries") in
  *b_two*) fail=$((fail + 1)); echo "FAIL - ONLY kept an unmatched project" ;;
  *) pass=$((pass + 1)); echo "ok - ONLY drops unmatched projects" ;;
esac

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
