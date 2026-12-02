#!/bin/zsh
# Build the app (release configuration), sign it and install it in /Applications.
#   scripts/build-app.sh [--no-install]
#
# Signing identity: ARCHIVISTE_SIGN_IDENTITY, by default "Archiviste Dev" (a self-signed
# certificate kept in 1Password, see README › Building). A stable identity keeps the macOS
# permissions (Automation of Mail) across builds; without one the app is signed ad hoc and
# loses them.
#   ARCHIVISTE_SIGN_KEYCHAIN        look for the identity in this keychain only (the release's own)
#   ARCHIVISTE_REQUIRE_SIGNATURE=1  fail instead of falling back to ad hoc
#
# Only "Archiviste Release" builds Archiviste.app. Any other build is "Archiviste Dev.app"
# (com.github.czj.archiviste.dev): it installs beside the real app without touching it, its
# permissions, its preferences or ~/.local/bin/archiviste, keeps its settings and rules in
# ~/.config/archiviste-dev, and never updates itself.
set -euo pipefail
ROOT="${0:A:h:h}"  # absolute: actool resolves relative paths against $PWD, not the cwd
cd "$ROOT"

swift build -c release --product ArchivisteApp
swift build -c release --product archiviste
BIN=$(swift build -c release --show-bin-path)

identity=${ARCHIVISTE_SIGN_IDENTITY:-Archiviste Dev}
if [[ $identity == "Archiviste Release" ]]; then name=Archiviste; else name="Archiviste Dev"; fi
APP="$ROOT/build/$name.app"
rm -rf "$ROOT/build/Archiviste.app" "$ROOT/build/Archiviste Dev.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [[ $name != Archiviste ]]; then
  plutil -replace CFBundleIdentifier -string com.github.czj.archiviste.dev "$APP/Contents/Info.plist"
  plutil -replace CFBundleName -string "$name" "$APP/Contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "$name" "$APP/Contents/Info.plist"
fi
cp "$BIN/ArchivisteApp" "$APP/Contents/MacOS/ArchivisteApp"
# Icon Composer icon (Liquid Glass layers) → Assets.car + AppIcon.icns
if ! xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$APP/Contents/Resources" --platform macosx \
     --minimum-deployment-target 27.0 --app-icon AppIcon \
     --output-partial-info-plist "$ROOT/build/icon-partial.plist" > "$ROOT/build/actool.log"; then
  echo "✗ actool: see build/actool.log" >&2
  exit 1
fi
# UI strings (English source, translated) → one .lproj per language
for catalog in Resources/Localizable.xcstrings Resources/InfoPlist.xcstrings; do
  xcrun xcstringstool compile "$catalog" --output-directory "$APP/Contents/Resources"
done
keychain=()
[[ -n ${ARCHIVISTE_SIGN_KEYCHAIN:-} ]] && keychain=("$ARCHIVISTE_SIGN_KEYCHAIN")
if security find-identity -p codesigning "${keychain[@]}" | grep -qF "\"$identity\""; then
  codesign --force --timestamp=none ${keychain:+--keychain} "${keychain[@]}" --sign "$identity" "$APP"
elif [[ ${ARCHIVISTE_REQUIRE_SIGNATURE:-} == 1 ]]; then
  echo "✗ no signing identity \"$identity\", and a signature is required" >&2
  exit 1
else
  echo "(no identity \"$identity\": ad hoc signature, macOS will ask for permissions again)" >&2
  codesign --force --sign - --timestamp=none "$APP"
fi
codesign --verify --strict "$APP"
echo "✓ $APP"

if [[ "${1:-}" != "--no-install" && $name != Archiviste ]]; then
  pkill -f "/$name.app/Contents/MacOS/ArchivisteApp" 2>/dev/null || true
  rm -rf "/Applications/$name.app"
  cp -R "$APP" /Applications/
  echo "✓ installed: /Applications/$name.app (the command: $BIN/archiviste)"
elif [[ "${1:-}" != "--no-install" ]]; then
  mkdir -p ~/.local/bin
  pkill -x ArchivisteApp 2>/dev/null || true
  pkill -x PDFNamerApp 2>/dev/null || true  # the app's name up to 1.0
  # /Applications only: an older copy in ~/Applications would be the one opening at login.
  rm -rf /Applications/"Archiviste.app" ~/Applications/"Archiviste.app" /Applications/"PDF Namer.app" \
         ~/Applications/"PDF Namer.app" ~/.local/bin/pdf-namer
  cp -R "$APP" /Applications/
  cp "$BIN/archiviste" ~/.local/bin/archiviste
  echo "✓ installed: /Applications/Archiviste.app and ~/.local/bin/archiviste"
fi
