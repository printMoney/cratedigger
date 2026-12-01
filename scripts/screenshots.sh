#!/usr/bin/env bash
# Takes the SPEC §16 screenshots of the Debug app into docs/screenshots/: main window
# empty, a channel detected (dark and light), the queue running, the resume question, the menu bar
# panel, the Library, Settings (General, Music, Network, Advanced).
# Real network (probe and a 3-track download) inside build/home-shots, never the user's
# own folders. Only our own windows are captured (build/bin/winid + screencapture -l).
#   scripts/screenshots.sh                         all of them
#   scripts/screenshots.sh settings-advanced …     only the named ones
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SHOTS_HOME="$BUILD_DIR/home-shots"
OUT="$ROOT/docs/screenshots"
CHANNEL="${SHOTS_CHANNEL_URL:-https://www.youtube.com/@discodelic_discos_viajantes/videos}"
WANTED="${*:-}"
wanted() { [[ -z "$WANTED" || " $WANTED " == *" $1 "* ]]; }

say "building the Debug app"
INCREMENTAL=1 "$ROOT/scripts/build.sh" Debug >/dev/null
APP_BIN="$(app_path Debug)/Contents/MacOS/Cratedigger"
mkdir -p "$BUILD_DIR/bin" "$OUT"
[[ "$BUILD_DIR/bin/winid" -nt "$ROOT/scripts/winid.swift" ]] || swiftc -O "$ROOT/scripts/winid.swift" -o "$BUILD_DIR/bin/winid"

# A fresh home every time, with the helper tools (copied from the smoke home if there).
rm -rf "$SHOTS_HOME/Music" "$SHOTS_HOME/Movies" "$SHOTS_HOME/Caches" "$SHOTS_HOME/Logs" "$SHOTS_HOME/Application Support/jobs.json" \
  "$SHOTS_HOME/Application Support/jobs.backup.json"
defaults delete "$SHOTS_HOME/settings" 2>/dev/null || true # through macOS, which caches preferences
mkdir -p "$SHOTS_HOME/Application Support"
if [[ ! -d "$SHOTS_HOME/Application Support/tools" ]]; then
  if [[ -d "$BUILD_DIR/smoke-home/Application Support/tools" ]]; then
    ditto "$BUILD_DIR/smoke-home/Application Support/tools" "$SHOTS_HOME/Application Support/tools"
  else
    swift build --package-path "$PACKAGE" --product cdctl -c release >/dev/null
    CRATEDIGGER_HOME="$SHOTS_HOME" "$(cdctl_path release)" tools install
  fi
fi

window() { # $1 = process ID (never another Cratedigger's window), $2 = text the line must contain
  "$BUILD_DIR/bin/winid" Cratedigger "$1" | awk -v f="$2" 'index($0, f) { print $1; exit }'
}

shoot() { # name, seconds to wait, window title, app arguments…
  local name="$1" wait="$2" title="$3"
  shift 3
  # The Library shot shows what the queue shot downloaded.
  wanted "$name" || { [[ "$name" == "queue-running" ]] && { wanted library || wanted resume-offer; }; } || return 0
  pkill -f "$APP_BIN" 2>/dev/null || true # only this Debug build, never another Cratedigger
  # The panel shows a running download of its own.
  [[ "$name" != "menu-bar-panel" ]] || rm -f "$SHOTS_HOME/Application Support/jobs.json" "$SHOTS_HOME/Application Support/jobs.backup.json"
  sleep 1
  CRATEDIGGER_HOME="$SHOTS_HOME" "$APP_BIN" "$@" >/dev/null 2>&1 &
  local pid=$! id=""
  for _ in $(seq 1 80); do
    id="$(window "$pid" "$title")"
    [[ -n "$id" ]] && break
    sleep 0.25
  done
  [[ -n "$id" ]] || fail "no \"$title\" window for $name"
  sleep "$wait"
  screencapture -x -o -l "$(window "$pid" "$title")" "$OUT/$name.png"
  say "captured docs/screenshots/$name.png"
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pkill -f "$SHOTS_HOME" 2>/dev/null || true # a yt-dlp still running for this home
}

DARK=(--demo-appearance dark)
LIGHT=(--demo-appearance light)
shoot main-empty 4 "Downloads" "${DARK[@]}"
shoot channel-detected 15 "Downloads" "${DARK[@]}" --demo-paste "$CHANNEL" --demo-mode music
shoot channel-detected-light 15 "Downloads" "${LIGHT[@]}" --demo-paste "$CHANNEL" --demo-mode music
shoot queue-running 16 "Downloads" "${DARK[@]}" --demo-paste "$CHANNEL" --demo-mode music --demo-max 3 --demo-download
shoot resume-offer 4 "Downloads" "${DARK[@]}" # what the queue shot interrupted
shoot library 4 "Library" "${DARK[@]}" --demo-tab library # the files the queue shot finished
shoot menu-bar-panel 16 "Menu Bar Panel" "${DARK[@]}" --demo-paste "$CHANNEL" --demo-mode music --demo-max 3 --demo-download --demo-panel --demo-clipboard-link
shoot settings 4 "Music" "${DARK[@]}" --demo-settings-tab music
shoot settings-general 4 "General" "${DARK[@]}" --demo-settings-tab general
shoot settings-network 4 "Network" "${DARK[@]}" --demo-settings-tab network
shoot settings-advanced 4 "Advanced" "${DARK[@]}" --demo-settings-tab advanced
say "SCREENSHOTS OK"
