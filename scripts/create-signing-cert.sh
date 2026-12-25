#!/bin/bash
# Creates the self-signed certificate that sign-release.sh uses, in the login keychain.
# macOS ties the permission to paste to the app's signature; an ad hoc signature is
# different for every build, so each update would lose the permission.
#
# Usage: create-signing-cert.sh [keychain]
set -euo pipefail

NAME="Clipwise Local Signing"
KEYCHAIN="${1:-$HOME/Library/Keychains/login.keychain-db}"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "\"$NAME\" already exists. Keeping it: a new one would lose the permission again."
    exit 0
fi

umask 077
DIR="$(mktemp -d)"
trap 'rm -rf "$DIR"' EXIT

cat > "$DIR/cert.conf" <<CONF
[req]
distinguished_name = name
x509_extensions = extensions
prompt = no
[name]
CN = $NAME
[extensions]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CONF

/usr/bin/openssl genrsa -out "$DIR/key.pem" 2048 2>/dev/null
/usr/bin/openssl req -x509 -new -sha256 -days 3650 -config "$DIR/cert.conf" -key "$DIR/key.pem" -out "$DIR/cert.pem"

# -x: the key can't be exported again. -T "": no app may use it without asking. Trusting
# codesign would let any process sign as Clipwise, since any process can run codesign.
security import "$DIR/key.pem" -k "$KEYCHAIN" -x -T "" >/dev/null
security import "$DIR/cert.pem" -k "$KEYCHAIN" >/dev/null
echo "Created \"$NAME\", valid for 10 years."
echo "When macOS asks whether codesign may use it, choose Allow, not Always Allow: after"
echo "Always Allow, any software on this Mac could sign as Clipwise and use its permission."
