#!/bin/zsh
# Builds, packages and publishes a GitHub release (tag v<version>) from a clean, pushed main.
# Usually run by GitHub Actions (.github/workflows/release.yml) when main gets a new version.
# Without arguments: the version of Resources/Info.plist, the notes of its CHANGELOG.md section.
#
#   scripts/release.sh [<version> [<notes.md>]]
#
# Assets, with fixed names so that releases/latest/download/<name> always works (scripts/install.sh):
#   Archiviste.zip         the app, signed with the Archiviste Release key (scripts/import-certificate.sh)
#   archiviste-cli.tar.gz  the command
#   SHA256SUMS
set -euo pipefail
ROOT="${0:A:h:h}"
cd "$ROOT"

die() { print -P "%F{red}✗%f $*" >&2; exit 1; }
(( $# <= 2 )) || die "usage : scripts/release.sh [<version> [<notes.md>]]"
plist=$(defaults read "$ROOT/Resources/Info" CFBundleShortVersionString)
VERSION=${${1:-$plist}#v}
if git ls-remote --exit-code -q --tags origin "refs/tags/v$VERSION" >/dev/null; then
  [[ -n ${GITHUB_ACTIONS:-} ]] || die "le tag v$VERSION existe déjà"
  print "v$VERSION est déjà publiée : rien à faire."; exit 0
fi
if (( $# == 2 )); then
  NOTES=${2:A}
  [[ -f $NOTES ]] || die "notes introuvables : $2"
else
  mkdir -p "$ROOT/build"
  NOTES="$ROOT/build/notes-$VERSION.md"
  "$ROOT/scripts/release-notes.sh" "$VERSION" > "$NOTES"
fi
[[ -z $(git status --porcelain) ]] || die "copie de travail non propre"
if [[ -z ${GITHUB_ACTIONS:-} ]]; then  # GitHub Actions checks out the pushed commit of main itself
  [[ $(git branch --show-current) == main ]] || die "à lancer depuis main"
  git fetch -q origin main
  [[ $(git rev-parse HEAD) == $(git rev-parse origin/main) ]] || die "main n'est pas à jour avec origin/main"
fi
[[ $plist == $VERSION ]] || die "Info.plist indique $plist, pas $VERSION"

swift test
ARCHIVISTE_SIGN_IDENTITY="Archiviste Release" ARCHIVISTE_REQUIRE_SIGNATURE=1 scripts/build-app.sh --no-install
# The requirement the app's updater and install.sh check (ArchivisteCore/Release.swift).
requirement=$(scripts/release-requirement.sh)
codesign --verify --strict -R="$requirement" "$ROOT/build/Archiviste.app" \
  || die "l’app n’est pas signée avec la clé Archiviste Release"
grep -qF "REQUIREMENT='$requirement'" scripts/install.sh || die "install.sh n’exige pas $requirement"
BINDIR=$(swift build -c release --show-bin-path)

OUT="$ROOT/build/release"
rm -rf "$OUT"
mkdir -p "$OUT"
ditto -c -k --keepParent "$ROOT/build/Archiviste.app" "$OUT/Archiviste.zip"
tar -C "$BINDIR" -czf "$OUT/archiviste-cli.tar.gz" archiviste
(cd "$OUT" && shasum -a 256 Archiviste.zip archiviste-cli.tar.gz > SHA256SUMS)

gh release create "v$VERSION" "$OUT/Archiviste.zip" "$OUT/archiviste-cli.tar.gz" "$OUT/SHA256SUMS" \
  --target "${GITHUB_SHA:-main}" --title "Archiviste $VERSION" --notes-file "$NOTES"
