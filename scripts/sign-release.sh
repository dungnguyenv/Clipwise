#!/bin/bash
# Signs a Release build with the certificate from create-signing-cert.sh, so that updates
# keep the permission to paste. Without that certificate it is signed ad hoc.
#
# Usage: sign-release.sh <Clipwise.app> [keychain]
set -euo pipefail

NAME="Clipwise Local Signing"
APP="$1"
KEYCHAIN="${2:-$HOME/Library/Keychains/login.keychain-db}"
ENTITLEMENTS="$(dirname "$0")/../Clipwise/Clipwise.entitlements"

HASH="$(security find-certificate -c "$NAME" -Z "$KEYCHAIN" 2>/dev/null | awk '/^SHA-1 hash:/ { print $3; exit }' || true)"
if [ -n "$HASH" ]; then
    IDENTITY=(--sign "$HASH" --keychain "$KEYCHAIN")
    RESULT="Signed with \"$NAME\"."
else
    IDENTITY=(--sign -)
    RESULT="note: \"$NAME\" not found, so this build is signed ad hoc and macOS will ask for
      permission to paste again. Run 'make signing-cert' once to avoid that."
fi

# Entitlements are given again rather than preserved: Xcode adds get-task-allow, which would
# let any other process control Clipwise and so use its permission.
SIGN=(codesign --force "${IDENTITY[@]}" --options runtime --timestamp=none)
HELPER="$APP/Contents/MacOS/ClipwiseOCR"

# Debug symbols name every source file by its full path, home folder included. The dSYMs
# next to the app keep them. Must come before signing.
strip -S "$APP/Contents/MacOS/Clipwise" "$HELPER" 2>/dev/null

"${SIGN[@]}" --identifier com.clipwise.app.ocr "$HELPER"
"${SIGN[@]}" --entitlements "$ENTITLEMENTS" "$APP"

codesign --verify --deep --strict "$APP"
for binary in "$APP" "$HELPER"; do
    if codesign -d --entitlements - "$binary" 2>/dev/null | grep -q get-task-allow; then
        echo "error: $binary still has get-task-allow" >&2
        exit 1
    fi
done
if nm -ap "$APP/Contents/MacOS/Clipwise" "$HELPER" 2>/dev/null | grep -q "$HOME"; then
    echo "error: the build still contains paths from $HOME" >&2
    exit 1
fi
echo "$RESULT"
