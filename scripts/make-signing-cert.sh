#!/bin/bash
# Creates a self-signed code signing certificate, "ClipPill Local Signing", in your login
# keychain. Apps signed with it keep the same identity across rebuilds, so macOS keeps
# ClipPill's Accessibility permission instead of asking again after every build.
# For your own Mac only: friends need a build signed with an Apple Developer ID.
# Safe to run twice: it does nothing if the certificate already exists.
set -euo pipefail

NAME="ClipPill Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "\"$NAME\" already exists."
  exit 0
fi

DIR="$(mktemp -d)"
trap 'rm -rf "$DIR"' EXIT
PASS="$(uuidgen)"

cat > "$DIR/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$DIR/key.pem" -out "$DIR/cert.pem" -config "$DIR/cert.cnf" 2>/dev/null
# -legacy: macOS's keychain can't read the newer PKCS#12 encryption.
LEGACY=""
openssl pkcs12 -help 2>&1 | grep -q -- "-legacy" && LEGACY="-legacy"
openssl pkcs12 -export $LEGACY -inkey "$DIR/key.pem" -in "$DIR/cert.pem" \
  -name "$NAME" -out "$DIR/$NAME.p12" -passout "pass:$PASS"

# The keychain names the key after the file, hence "$NAME.p12".
security import "$DIR/$NAME.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
echo "Created \"$NAME\" in your login keychain."

# Without this, macOS asks "codesign wants to access key" on every build.
# It asks for your Mac login password here, in this Terminal window.
echo "Allowing codesign to use the key without asking each time."
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -l "$NAME" "$KEYCHAIN" >/dev/null
