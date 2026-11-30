#!/usr/bin/env bash
# Builds a Debug app and launches it. Extra arguments are passed to the app,
# e.g. scripts/run.sh --demo-state channel
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

INCREMENTAL=1 "$ROOT/scripts/build.sh" Debug >/dev/null
APP="$(app_path Debug)"
pkill -f "$APP/Contents/MacOS/Cratedigger" 2>/dev/null || true # only the Debug build
say "launching $APP $*"
if [[ $# -gt 0 ]]; then
  open -n "$APP" --args "$@"
else
  open -n "$APP"
fi
