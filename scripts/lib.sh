#!/usr/bin/env bash
# Shared paths for the scripts. The project path contains a space: always quote.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$ROOT/Cratedigger.xcodeproj"
PACKAGE="$ROOT/Packages/CratediggerKit"
BUILD_DIR="$ROOT/build"
RESULTS="$BUILD_DIR/results"
DESTINATION="platform=macOS,arch=arm64"

# Debug builds live in a folder Spotlight doesn't index: the user only ever finds the Release app.
derived_path() { # $1 = Debug|Release
  # release.sh builds into its own folder (RELEASE_DERIVED), so the copy the user runs stays untouched.
  if [[ "$1" == "Debug" ]]; then echo "$BUILD_DIR/Debug.noindex"; else echo "${RELEASE_DERIVED:-$BUILD_DIR/DerivedData}"; fi
}

app_path() { # $1 = Debug|Release
  echo "$(derived_path "$1")/Build/Products/$1/Cratedigger.app"
}

cdctl_path() { # $1 = debug|release
  echo "$PACKAGE/.build/$1/cdctl"
}

say() { printf '\033[1m==> %s\033[0m\n' "$*"; }
fail() { printf '\033[31mFAILED: %s\033[0m\n' "$*" >&2; exit 1; }
