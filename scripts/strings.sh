#!/usr/bin/env bash
# Updates the String Catalogs (app and kit) from the texts in the code: new texts are
# added, texts that are gone are marked stale, translations stay.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# A clean build: the compiler lists the texts of the files it compiles.
"$ROOT/scripts/build.sh" Debug >/dev/null
objects="$(derived_path Debug)/Build/Intermediates.noindex"
sync_catalog() { # $1 = catalog, $2 = folder with the .stringsdata files
  [[ -d "$2" ]] || fail "no build products in $2"
  find "$2" -name '*.stringsdata' -print0 | xargs -0 xcrun xcstringstool sync "$1" --stringsdata
  say "$(basename "$(dirname "$(dirname "$1")")"): $(xcrun xcstringstool print "$1" | wc -l | tr -d ' ') texts"
}
sync_catalog "$ROOT/App/Resources/Localizable.xcstrings" "$objects/Cratedigger.build/Debug/Cratedigger.build/Objects-normal"
sync_catalog "$PACKAGE/Sources/CratediggerKit/Resources/Localizable.xcstrings" "$objects/CratediggerKit.build/Debug/CratediggerKit-t.build/Objects-normal"
