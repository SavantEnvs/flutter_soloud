#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# Runs upstream's own native test suite: the ctest tests of test/CMakeLists.txt, built by build.sh with
# normal flags (no sanitizers, no NDEBUG), like .github/workflows/tests.yaml does. Excluded (only):
#   native_decoder_test  its AAC case asserts a decode through FFmpeg's libavcodec (dlopen'ed on Linux),
#                        which the image does not have: "libavcodec not available on Linux host".
#   device_stop_test     fails 5 runs in 6 even alone, on an idle machine: its last case trips miniaudio's own
#                        assert(ma_device_get_state(pDevice) == ma_device_state_started) in ma_device_stop()
#                        (src/soloud/src/backend/miniaudio/miniaudio.h:44553), a timing race that needs no
#                        device but is not deterministic here, so it cannot be an oracle.
# (render_ring_device_test needs an audio device and vst3_param_changes_test a VST3 SDK: upstream's
#  own tests skip themselves there, and they are counted as skipped below.)
T="$SRC/build/mayhem-tests"
[ -f "$T/CTestTestfile.cmake" ] || { echo "MISSING ctest tree $T (build.sh bug)" >&2; exit 2; }
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
passed=0; failed=0; skipped=0

# batch <tag> <jobs> <ctest selection args...>: runs ctest, adds to passed/failed/skipped.
batch() {
  local tag="$1" jobs="$2"; shift 2
  local log="$WORK/$tag.log" junit="$WORK/$tag.xml" p f s n c silent=0
  # A test that fails once is retried once.
  ctest --test-dir "$T" -j"$jobs" --timeout 900 --repeat until-pass:2 "$@" \
    -V --output-log "$log" --output-junit "$junit" > /dev/null 2>&1
  p=$(grep -c 'status="run"' "$junit" || true); f=$(grep -c 'status="fail"' "$junit" || true)
  s=$(grep -c 'status="notrun"' "$junit" || true)
  # Behavioral check: every test of this suite prints what it asserts. A test that "passed" with no
  # output of its own (a neutered, exit(0) binary) is not a pass.
  for n in $(grep -oE '^[0-9]+: Test command' "$log" | cut -d: -f1 | sort -un); do
    c=$(grep -E "^$n: " "$log" | grep -cvE "^$n: (Test command|Working Directory|Test timeout|Environment|Test +#|$)" || true)
    if [ "$c" -eq 0 ]; then
      echo "FAIL: ctest #$n printed nothing: $(grep -E "^$n: Test command" "$log" | head -1)" >&2; silent=$((silent+1))
    fi
  done
  grep -E 'status="fail"' -B0 "$junit" | grep -o 'name="[^"]*"' | sed 's/^/FAIL: /' >&2 || true
  p=$(( p - silent )); [ "$p" -ge 0 ] || p=0
  passed=$(( passed + p )); failed=$(( failed + f + silent )); skipped=$(( skipped + s ))
}

# The tests are timing-sensitive, so not all cores.
batch main 4 -E '^native_decoder_test$|^device_stop_test$'
[ $(( passed + failed )) -gt 0 ] || { echo "FAIL: ctest ran no tests" >&2; failed=1; }

emit_ctrf "cmake-ctest" "$passed" "$failed" "$skipped"
