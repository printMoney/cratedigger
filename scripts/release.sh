#!/usr/bin/env bash
# Makes the file that gets published: build/Cratedigger.zip.
# Runs the tests, builds Release (in its own folder, so a running copy isn't touched),
# checks version numbers and the bundle, zips it, then unpacks the zip into a temporary
# folder, verifies the signature and starts that copy with a test home until its window shows.
#   scripts/release.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

NAME="Cratedigger"
ZIP="$BUILD_DIR/$NAME.zip"
export RELEASE_DERIVED="$BUILD_DIR/Release.noindex"
APP="$(app_path Release)"

MIN_TESTS="${MIN_TESTS:-300}" "$ROOT/scripts/test.sh"
rm -f "$ZIP" # a failed run must not leave an older zip that looks like the result
"$ROOT/scripts/build.sh" Release

say "checking version numbers"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist"; }
KIT_FILE="$PACKAGE/Sources/CratediggerKit/AppInfo.swift"
VERSION="$(plist CFBundleShortVersionString)"
BUILD_NUMBER="$(plist CFBundleVersion)"
KIT_VERSION="$(sed -nE 's/.*kitVersion = "([^"]+)".*/\1/p' "$KIT_FILE")"
BUNDLE_ID="$(sed -nE 's/.*bundleIdentifier = "([^"]+)".*/\1/p' "$KIT_FILE")"
LOG_VERSION="$(sed -nE 's/^## ([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' "$ROOT/CHANGELOG.md" | head -1)"
[[ "$VERSION" == "$KIT_VERSION" ]] || fail "app is $VERSION but AppInfo.kitVersion is $KIT_VERSION"
[[ "$VERSION" == "$LOG_VERSION" ]] || fail "app is $VERSION but CHANGELOG.md starts with $LOG_VERSION"
[[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || fail "build number '$BUILD_NUMBER' is not a number"
[[ "$(plist CFBundleIdentifier)" == "$BUNDLE_ID" ]] || fail "bundle ID differs from AppInfo.bundleIdentifier"
[[ "$(lipo -archs "$APP/Contents/MacOS/$NAME")" == "arm64" ]] || fail "the app is not arm64 only"
say "version $VERSION ($BUILD_NUMBER), $BUNDLE_ID, arm64, macOS $(plist LSMinimumSystemVersion)+"

say "checking that nothing personal is inside"
SIGNATURE="$(codesign -dvv "$APP" 2>&1)"
grep -q "^Signature=adhoc" <<<"$SIGNATURE" || fail "not signed ad hoc: a certificate would carry a name"
for needle in "$HOME" "/Users/"; do
  if grep -raqF -- "$needle" "$APP"; then fail "the app contains a path from this Mac ($needle)"; fi
done

say "zipping"
ditto -c -k --keepParent --norsrc --noextattr --noqtn "$APP" "$ZIP"

say "verifying the zip"
CHECK="$(mktemp -d "${TMPDIR:-/tmp}/cratedigger-release.XXXXXX")"
APP_PID=""
cleanup() {
  if [[ -n "$APP_PID" ]]; then
    kill "$APP_PID" 2>/dev/null || true
    wait "$APP_PID" 2>/dev/null || true
  fi
  rm -rf "$CHECK"
}
trap cleanup EXIT
mkdir -p "$CHECK/unpacked" "$CHECK/home" "$BUILD_DIR/bin"
ditto -x -k "$ZIP" "$CHECK/unpacked"
UNPACKED="$CHECK/unpacked/$NAME.app"
codesign --verify --deep --strict "$UNPACKED" || fail "the signature of the unpacked app is broken"
say "signature ok"

WINID="$BUILD_DIR/bin/winid"
[[ "$WINID" -nt "$ROOT/scripts/winid.swift" ]] || swiftc -O "$ROOT/scripts/winid.swift" -o "$WINID"
CRATEDIGGER_HOME="$CHECK/home" "$UNPACKED/Contents/MacOS/$NAME" >"$CHECK/app.log" 2>&1 &
APP_PID=$!
WINDOW=""
for _ in $(seq 1 60); do
  kill -0 "$APP_PID" 2>/dev/null || { cat "$CHECK/app.log" >&2; fail "the unpacked app quit by itself"; }
  # A normal window (layer 0) of a real size: not the menu bar icon.
  WINDOW="$("$WINID" "$NAME" "$APP_PID" | awk '$2 == 0 { split($3, s, "x"); if (s[1] >= 400 && s[2] >= 300) { print; exit } }')"
  [[ -n "$WINDOW" ]] && break
  sleep 0.5
done
[[ -n "$WINDOW" ]] || fail "no window within 30 s"
sleep 3
kill -0 "$APP_PID" 2>/dev/null || { cat "$CHECK/app.log" >&2; fail "the unpacked app quit by itself"; }
say "the unpacked app runs, window: $WINDOW"

echo "size:    $(stat -f %z "$ZIP") bytes ($(du -h "$ZIP" | cut -f1 | tr -d ' '))"
SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
echo "SHA-256: $SHA"
# For exactly this zip: another build has another checksum.
echo "Homebrew, Casks/cratedigger.rb in printMoney/homebrew-tap (after publishing this zip):"
echo "  version \"$VERSION\""
echo "  sha256 \"$SHA\""
echo "RELEASE OK ($VERSION) → $ZIP"
