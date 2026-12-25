#!/bin/bash
# Signs a Release build with the certificate from create-signing-cert.sh, so that updates
# keep the permission to paste. Without that certificate the build stays ad hoc signed.
#
# Usage: sign-release.sh <Clipwise.app> [keychain]
set -euo pipefail

NAME="Clipwise Local Signing"
APP="$1"
KEYCHAIN="${2:-$HOME/Library/Keychains/login.keychain-db}"
ENTITLEMENTS="$(dirname "$0")/../Clipwise/Clipwise.entitlements"

HASH="$(security find-certificate -c "$NAME" -Z "$KEYCHAIN" 2>/dev/null | awk '/^SHA-1 hash:/ { print $3; exit }' || true)"
if [ -z "$HASH" ]; then
    echo "note: \"$NAME\" not found, so this build is ad hoc signed and macOS will ask for"
    echo "      permission to paste again. Run 'make signing-cert' once to avoid that."
    exit 0
fi

# Entitlements are given again rather than preserved: Xcode adds get-task-allow, which would
# let any other process control Clipwise and so use its permission.
SIGN=(codesign --force --sign "$HASH" --keychain "$KEYCHAIN" --options runtime --timestamp=none)
"${SIGN[@]}" --identifier com.clipwise.app.ocr "$APP/Contents/MacOS/ClipwiseOCR"
"${SIGN[@]}" --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --deep --strict "$APP"
echo "Signed with \"$NAME\"."
