#!/bin/sh
# Prints the code requirement every published Archiviste.app meets: its bundle id, signed with the
# Archiviste Release certificate. Read from ArchivisteCore/Release.swift, the single source the
# app's updater uses too.
set -eu
src="$(dirname "$0")/../Sources/ArchivisteCore/Release.swift"
id=$(sed -n 's/.*bundleID = "\([^"]*\)".*/\1/p' "$src")
sha=$(sed -n 's/.*certificateSHA1 = "\([^"]*\)".*/\1/p' "$src")
[ -n "$id" ] && [ -n "$sha" ] || { echo "Release.swift : bundleID ou certificateSHA1 introuvable" >&2; exit 1; }
printf 'identifier "%s" and certificate root = H"%s"\n' "$id" "$sha"
