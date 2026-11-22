#!/usr/bin/env bash
# Real-network smoke tests (SPEC §16). Everything happens inside build/smoke-home,
# never in the user's own Music/Movies/Library folders. Prints SMOKE OK when every
# check passes. Arguments go to `cdctl smoke`, e.g. scripts/smoke.sh --only 1,4
# Scenario 4's channel can be replaced with SMOKE_CHANNEL_URL=<channel videos URL>.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

export CRATEDIGGER_HOME="$BUILD_DIR/smoke-home"
mkdir -p "$CRATEDIGGER_HOME"

say "building cdctl (release)"
swift build --package-path "$PACKAGE" --product cdctl -c release 2>&1 | tail -1
CDCTL="$(cdctl_path release)"

say "smoke tests (real network) → full output in build/results/smoke.log"
mkdir -p "$RESULTS"
"$CDCTL" smoke "$@" 2>&1 | tee "$RESULTS/smoke.log"
