#!/usr/bin/env bash
# Shared paths for the scripts. The project path contains a space: always quote.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$ROOT/Cratedigger.xcodeproj"
PACKAGE="$ROOT/Packages/CratediggerKit"
BUILD_DIR="$ROOT/build"
DERIVED="$BUILD_DIR/DerivedData"
RESULTS="$BUILD_DIR/results"
DESTINATION="platform=macOS,arch=arm64"

app_path() { # $1 = Debug|Release
  echo "$DERIVED/Build/Products/$1/Cratedigger.app"
}

cdctl_path() { # $1 = debug|release
  echo "$PACKAGE/.build/$1/cdctl"
}

say() { printf '\033[1m==> %s\033[0m\n' "$*"; }
fail() { printf '\033[31mFAILED: %s\033[0m\n' "$*" >&2; exit 1; }
