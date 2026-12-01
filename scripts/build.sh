#!/usr/bin/env bash
# Builds the app (Release by default) and the cdctl dev tool.
# Fails on any error OR warning (Xcode's own count from the result bundle).
#   scripts/build.sh              clean Release build
#   scripts/build.sh Debug        clean Debug build
#   INCREMENTAL=1 scripts/build.sh Debug   skip "clean" (faster while iterating)
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CONFIG="${1:-Release}"
ACTIONS=(clean build)
[[ "${INCREMENTAL:-0}" == "1" ]] && ACTIONS=(build)

# The user runs the Release app from this folder: never replace it under their feet.
if [[ "$CONFIG" == "Release" ]] && pgrep -f "$(app_path Release)/Contents/MacOS/Cratedigger" >/dev/null; then
  fail "Cratedigger is running from this build: quit it first."
fi

mkdir -p "$RESULTS"
RESULT="$RESULTS/build-$CONFIG.xcresult"
LOG="$RESULTS/build-$CONFIG.log"
rm -rf "$RESULT"

say "xcodebuild $CONFIG (${ACTIONS[*]})"
if ! xcodebuild -project "$PROJECT" -scheme Cratedigger -configuration "$CONFIG" \
    -derivedDataPath "$(derived_path "$CONFIG")" -destination "$DESTINATION" \
    -resultBundlePath "$RESULT" "${ACTIONS[@]}" >"$LOG" 2>&1; then
  grep -E "error:" "$LOG" | sort -u | head -40 >&2 || true
  fail "xcodebuild failed (full log: $LOG)"
fi

SUMMARY="$(xcrun xcresulttool get build-results --path "$RESULT")"
ERRORS="$(jq '.errorCount' <<<"$SUMMARY")"
WARNINGS="$(jq '.warningCount + .analyzerWarningCount' <<<"$SUMMARY")"
if [[ "$WARNINGS" != "0" || "$ERRORS" != "0" ]]; then
  jq -r '.warnings[]?, .errors[]? | "\(.sourceURL // "") \(.message)"' <<<"$SUMMARY" >&2
  fail "app build has $ERRORS error(s) and $WARNINGS warning(s)"
fi
say "app: 0 errors, 0 warnings → $(app_path "$CONFIG")"

SWIFT_CONFIG="$(tr '[:upper:]' '[:lower:]' <<<"$CONFIG")"
say "swift build cdctl ($SWIFT_CONFIG)"
SWIFT_LOG="$RESULTS/swift-build-$SWIFT_CONFIG.log"
if ! swift build --package-path "$PACKAGE" -c "$SWIFT_CONFIG" --product cdctl >"$SWIFT_LOG" 2>&1; then
  grep -E "error:" "$SWIFT_LOG" | sort -u | head -40 >&2 || true
  fail "swift build failed (full log: $SWIFT_LOG)"
fi
if grep -E "warning:" "$SWIFT_LOG" | grep -v "^warning: '.*': found .* file(s) which are unhandled" >/dev/null; then
  grep -E "warning:" "$SWIFT_LOG" | sort -u >&2
  fail "cdctl build has warnings"
fi
say "cdctl: 0 errors, 0 warnings → $(cdctl_path "$SWIFT_CONFIG")"
echo "BUILD OK ($CONFIG)"
