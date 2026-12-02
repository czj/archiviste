#!/bin/zsh
# Puts the "Archiviste Dev" signing identity in the login keychain, once per Mac, for
# scripts/build-app.sh: test builds then keep their macOS permissions from one build to the next.
#
# The identity is the 1Password document "Archiviste Dev signing identity" (a PEM file holding
# the self-signed certificate and its key), read with the 1Password CLI (`op`, with "Integrate
# with 1Password CLI" on in 1Password › Settings › Developer). The key only goes through a
# private temporary folder, deleted on exit.
set -euo pipefail
name="Archiviste Dev"
if security find-identity -p codesigning | grep -qF "\"$name\""; then
  echo "✓ \"$name\" is already in the keychain"
  exit 0
fi
umask 077
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
op document get "$name signing identity" --out-file "$tmp/identity.pem" >/dev/null
# macOS's own LibreSSL: it writes the key in the traditional format, the one security import reads.
/usr/bin/openssl x509 -in "$tmp/identity.pem" -out "$tmp/certificate.pem"
/usr/bin/openssl rsa -in "$tmp/identity.pem" -out "$tmp/key.pem"
keychain=$(security default-keychain | tr -d ' "')
security import "$tmp/certificate.pem" -k "$keychain" -t cert -f x509 >/dev/null
security import "$tmp/key.pem" -k "$keychain" -t priv -f openssl -T /usr/bin/codesign >/dev/null
security find-identity -p codesigning | grep -qF "\"$name\""
echo "✓ \"$name\" imported into $keychain"
