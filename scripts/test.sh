#!/usr/bin/env bash
# Runs the CratediggerKit unit tests (Swift Testing) and prints the test count.
#   scripts/test.sh              all tests
#   scripts/test.sh --filter X   only tests matching X
#   MIN_TESTS=120 scripts/test.sh   also fail if fewer tests ran
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mkdir -p "$RESULTS"
LOG="$RESULTS/test.log"
say "swift test"
set +e
swift test --package-path "$PACKAGE" "$@" 2>&1 | tee "$LOG" | grep -E "(✘|error:|warning:|Test run with)"
STATUS="${PIPESTATUS[0]}"
set -e

if grep -E "^(.*/)?Sources/.*warning:|^(.*/)?Tests/.*warning:" "$LOG" >/dev/null; then
  fail "tests compiled with warnings (see $LOG)"
fi
[[ "$STATUS" == "0" ]] || fail "swift test exited $STATUS (full log: $LOG)"

COUNT="$(grep -Eo "Test run with [0-9]+ tests?" "$LOG" | tail -1 | grep -Eo "[0-9]+")"
COUNT="${COUNT:-0}"
if [[ -n "${MIN_TESTS:-}" && "$COUNT" -lt "$MIN_TESTS" ]]; then
  fail "only $COUNT tests ran (need ≥ $MIN_TESTS)"
fi
echo "TESTS OK ($COUNT tests)"
