#!/usr/bin/env bash
# Builds a Debug app and launches it with a test home (build/home-run), never with the
# user's real folders. Extra arguments are passed to the app, e.g.
# scripts/run.sh --demo-paste "https://youtu.be/BHcfpV8vUZU"
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

INCREMENTAL=1 "$ROOT/scripts/build.sh" Debug >/dev/null
APP="$(app_path Debug)"
HOME_DIR="$BUILD_DIR/home-run"
mkdir -p "$HOME_DIR/Application Support"
if [[ ! -d "$HOME_DIR/Application Support/tools" && -d "$BUILD_DIR/smoke-home/Application Support/tools" ]]; then
  ditto "$BUILD_DIR/smoke-home/Application Support/tools" "$HOME_DIR/Application Support/tools"
fi
pkill -f "$APP/Contents/MacOS/Cratedigger" 2>/dev/null || true # only the Debug build
say "launching $APP $* (test home: $HOME_DIR)"
if [[ $# -gt 0 ]]; then
  open -n "$APP" --env CRATEDIGGER_HOME="$HOME_DIR" --args "$@"
else
  open -n "$APP" --env CRATEDIGGER_HOME="$HOME_DIR"
fi
