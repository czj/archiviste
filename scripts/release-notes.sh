#!/bin/zsh
# Prints the CHANGELOG.md section of a version (between "## <version>" and the next "## "),
# the release notes: scripts/release-notes.sh 1.2.1 > notes.md
set -euo pipefail
ROOT="${0:A:h:h}"
(( $# == 1 )) || { print "usage : scripts/release-notes.sh <version>" >&2; exit 1 }
VERSION=${1#v}
notes=$(awk -v v="$VERSION" '
  /^## / { if (found) exit; if (index($0, "## " v " ") == 1 || $0 == "## " v) { found = 1; next } }
  found' "$ROOT/CHANGELOG.md")
[[ -n ${notes//[[:space:]]/} ]] || { print "✗ pas de section « ## $VERSION » dans CHANGELOG.md" >&2; exit 1 }
print -r -- "$notes"
