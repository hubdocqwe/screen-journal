#!/bin/bash
set -euo pipefail

IDENTITY_NAME="ScreenJournal Local Signing"
KEYCHAIN="$HOME/Library/Keychains/ScreenJournal.keychain-db"
KEYCHAIN_PASS="screenjournal"
LOGIN_KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Dedicated signing keychain so `codesign` never blocks on a keychain password dialog.
if [ ! -f "$KEYCHAIN" ]; then
  security create-keychain -p "$KEYCHAIN_PASS" "$KEYCHAIN"
fi
security unlock-keychain -p "$KEYCHAIN_PASS" "$KEYCHAIN"
security set-keychain-settings -lut 21600 "$KEYCHAIN"

if security find-certificate -c "$IDENTITY_NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "Signing certificate already present in $KEYCHAIN"
else
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" \
    -subj "/CN=$IDENTITY_NAME" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -addext "basicConstraints=critical,CA:FALSE" >/dev/null 2>&1

  openssl pkcs12 -export -legacy -out "$WORK/cert.p12" \
    -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -passout pass:screenjournal -name "$IDENTITY_NAME" >/dev/null 2>&1

  security import "$WORK/cert.p12" \
    -k "$KEYCHAIN" \
    -P "screenjournal" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
  echo "Imported self-signed identity into $KEYCHAIN"
fi

# Let codesign use the key without a GUI authorization prompt.
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASS" "$KEYCHAIN" >/dev/null

# User-level code-signing trust for the certificate.
security find-certificate -c "$IDENTITY_NAME" -p "$KEYCHAIN" > "$WORK/exported.pem"
security add-trusted-cert -p codeSign -k "$LOGIN_KEYCHAIN" "$WORK/exported.pem" >/dev/null 2>&1 || true

echo "Signing identity ready:"
security find-identity -v -p codesigning "$KEYCHAIN" || true
