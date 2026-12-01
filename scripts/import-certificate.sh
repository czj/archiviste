#!/bin/sh
# Imports the release signing identity ("Archiviste Release", a self-signed certificate) into a
# throwaway keychain, for scripts/build-app.sh. Used by the release workflow; the secrets live in
# the GitHub environment "release", which only main can use.
#
#   SIGNING_CERTIFICATE_P12       the .p12, base64
#   SIGNING_CERTIFICATE_PASSWORD  its password
#
# Prints the keychain path; in GitHub Actions also exports it as ARCHIVISTE_SIGN_KEYCHAIN.
set -eu
: "${SIGNING_CERTIFICATE_P12:?missing}" "${SIGNING_CERTIFICATE_PASSWORD:?missing}"
dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/signing.XXXXXX")
keychain="$dir/signing.keychain-db"
password=$(uuidgen)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
printf '%s' "$SIGNING_CERTIFICATE_P12" | base64 -D > "$dir/identity.p12"
security import "$dir/identity.p12" -k "$keychain" -P "$SIGNING_CERTIFICATE_PASSWORD" -T /usr/bin/codesign >/dev/null
rm -f "$dir/identity.p12"
# Lets codesign use the key without a confirmation dialog.
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
if [ -n "${GITHUB_ENV:-}" ]; then echo "ARCHIVISTE_SIGN_KEYCHAIN=$keychain" >> "$GITHUB_ENV"; fi
echo "$keychain"
